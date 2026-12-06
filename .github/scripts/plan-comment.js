// Builds a short PR comment from one environment's Terraform plan and posts it,
// or updates the comment from the previous run. Called by terraform.yaml through
// actions/github-script.
//
// The summary lists only what will change:
//   - resources grouped by action (destroy, replace, update, create)
//   - for updates and replaces, only the attributes that change: old -> new
//
// The full plan is still printed in the act log.
//
// Test locally without GitHub:
//   terraform plan -var-file=staging.tfvars -out=tfplan
//   terraform show -json tfplan > plan.json
//   node .github/scripts/plan-comment.js plan.json staging

const fs = require('fs');

const MAX_BODY = 60000; // GitHub's comment limit is 65536 characters
const MAX_ATTRS_PER_RESOURCE = 25;
const MAX_VALUE_LEN = 80;
const MAX_ERROR_LEN = 4000;

// Most dangerous first, so destroys are the first thing a reviewer sees.
const GROUPS = [
  { action: 'delete', title: '🗑️ Destroy' },
  { action: 'replace', title: '♻️ Replace (destroy, then create)' },
  { action: 'update', title: '🔄 Update in place' },
  { action: 'create', title: '➕ Create' },
];

const isObj = (v) => v !== null && typeof v === 'object';
const norm = (v) => (v === undefined ? null : v);

// Terraform's actions list -> one of: create, update, delete, replace (or null for no-op/read).
function actionOf(actions) {
  if (actions.includes('delete') && actions.includes('create')) return 'replace';
  if (actions.length === 1 && ['create', 'update', 'delete'].includes(actions[0])) return actions[0];
  return null;
}

// Step into the matching part of an after_unknown / *_sensitive tree.
// `true` at a parent means "everything below is unknown/sensitive".
function child(tree, key) {
  if (tree === true) return true;
  return isObj(tree) ? tree[key] : undefined;
}

function hasTrue(tree) {
  if (tree === true) return true;
  return isObj(tree) && Object.values(tree).some(hasTrue);
}

function show(value, sensitive, emptyLabel) {
  if (hasTrue(sensitive)) return '_(sensitive)_';
  if (value === undefined || value === null) return emptyLabel;
  let s = JSON.stringify(value);
  if (s.length > MAX_VALUE_LEN) s = s.slice(0, MAX_VALUE_LEN - 1) + '…';
  return '`' + s.replace(/`/g, "'") + '`';
}

function joinPath(path, key, inArray) {
  if (inArray) return `${path}[${key}]`;
  return path ? `${path}.${key}` : String(key);
}

// Walk before/after side by side and collect only leaf values that differ.
function collectChanges(before, after, unknown, sensBefore, sensAfter, path, out) {
  if (unknown === true) {
    out.push({ path, before: show(before, sensBefore, '_(none)_'), after: '_(known after apply)_' });
    return;
  }
  if (isObj(before) && isObj(after) && Array.isArray(before) === Array.isArray(after)) {
    const inArray = Array.isArray(after);
    const keys = inArray
      ? [...Array(Math.max(before.length, after.length)).keys()]
      : [...new Set([...Object.keys(before), ...Object.keys(after)])].sort();
    for (const k of keys) {
      collectChanges(
        before[k], after[k],
        child(unknown, k), child(sensBefore, k), child(sensAfter, k),
        joinPath(path, k, inArray), out,
      );
    }
    return;
  }
  if (JSON.stringify(norm(before)) !== JSON.stringify(norm(after))) {
    out.push({ path, before: show(before, sensBefore, '_(none)_'), after: show(after, sensAfter, '_(removed)_') });
  }
}

function pathToString(parts) {
  return parts.reduce((acc, p) => joinPath(acc, p, typeof p === 'number'), '');
}

function attributeChanges(change) {
  const out = [];
  collectChanges(
    change.before, change.after, change.after_unknown,
    change.before_sensitive, change.after_sensitive, '', out,
  );

  // tags_all = tags + provider default_tags. Hide tags_all lines that repeat a
  // tags line, so only real default_tags changes show up under tags_all.
  const tagPaths = new Set(out.filter((c) => c.path.startsWith('tags.')).map((c) => c.path.slice(5)));
  const changes = out.filter((c) => !(c.path.startsWith('tags_all.') && tagPaths.has(c.path.slice(9))));

  // Mark attributes that force a replace.
  const forcing = new Set((change.replace_paths || []).map(pathToString));
  for (const c of changes) {
    if ([...forcing].some((f) => c.path === f || c.path.startsWith(f + '.') || c.path.startsWith(f + '['))) {
      c.forcesReplace = true;
    }
  }
  return changes;
}

function renderResource(rc, action) {
  const lines = [`- \`${rc.address}\``];
  if (action === 'update' || action === 'replace') {
    const changes = attributeChanges(rc.change);
    for (const c of changes.slice(0, MAX_ATTRS_PER_RESOURCE)) {
      const flag = c.forcesReplace ? ' ⚠️ **forces replacement**' : '';
      lines.push(`  - \`${c.path}\`: ${c.before} → ${c.after}${flag}`);
    }
    if (changes.length > MAX_ATTRS_PER_RESOURCE) {
      lines.push(`  - _…and ${changes.length - MAX_ATTRS_PER_RESOURCE} more (see the act log)_`);
    }
  }
  return lines.join('\n');
}

function buildSummary(plan, env, sha) {
  const byAction = { create: [], update: [], delete: [], replace: [] };
  for (const rc of plan.resource_changes || []) {
    const action = actionOf(rc.change.actions);
    if (action) byAction[action].push(rc);
  }

  const add = byAction.create.length + byAction.replace.length;
  const change = byAction.update.length;
  const destroy = byAction.delete.length + byAction.replace.length;

  const lines = [`### ✅ Terraform plan: \`${env}\``];

  if (add + change + destroy === 0) {
    lines.push('**No changes.** Infrastructure matches the configuration.');
  } else {
    lines.push(`**${add} to add · ${change} to change · ${destroy} to destroy**`);
    for (const { action, title } of GROUPS) {
      const list = byAction[action];
      if (!list.length) continue;
      lines.push('', `#### ${title} (${list.length})`);
      for (const rc of list) lines.push(renderResource(rc, action));
    }
  }

  // Changes made outside Terraform since the last apply (someone edited by hand).
  const drift = (plan.resource_drift || []).filter((rc) => actionOf(rc.change.actions));
  if (drift.length) {
    lines.push('', `#### 👀 Changed outside Terraform (${drift.length})`);
    for (const rc of drift) lines.push(`- \`${rc.address}\` (${actionOf(rc.change.actions)})`);
  }

  lines.push('', `<sub>commit ${sha.slice(0, 7)} · full plan in the act log</sub>`);
  return lines.join('\n');
}

function buildFailure(env, sha) {
  let excerpt = 'No plan output: an earlier step failed. See the act log.';
  if (fs.existsSync('plan.log')) {
    const log = fs.readFileSync('plan.log', 'utf8');
    const start = log.indexOf('Error:');
    excerpt = (start >= 0 ? log.slice(start) : log.slice(-MAX_ERROR_LEN)).slice(0, MAX_ERROR_LEN).trim();
  }
  return [
    `### ❌ Terraform plan failed: \`${env}\``,
    '',
    '```text',
    excerpt,
    '```',
    '',
    `<sub>commit ${sha.slice(0, 7)} · full output in the act log</sub>`,
  ].join('\n');
}

// Entry point for actions/github-script.
async function run({ github, context, core }) {
  const env = process.env.ENVIRONMENT;
  const ok = process.env.PLAN_OUTCOME === 'success' && fs.existsSync('plan.json');
  const prNumber = process.env.PR_NUMBER;

  // Hidden marker: lets the next run find and update this comment.
  const marker = `<!-- terraform-plan:${env} -->`;
  let body = ok
    ? buildSummary(JSON.parse(fs.readFileSync('plan.json', 'utf8')), env, context.sha)
    : buildFailure(env, context.sha);
  if (body.length > MAX_BODY) body = body.slice(0, MAX_BODY) + '\n\n_…truncated, see the act log_';
  body = `${marker}\n${body}`;

  if (!prNumber) {
    core.info('No pr_number given: printing the comment instead of posting it.\n\n' + body);
    return;
  }

  const { owner, repo } = context.repo;
  const issue_number = Number(prNumber);
  const comments = await github.paginate(github.rest.issues.listComments, { owner, repo, issue_number });
  const existing = comments.find((c) => c.body.includes(marker));

  if (existing) {
    await github.rest.issues.updateComment({ owner, repo, comment_id: existing.id, body });
    core.info(`Updated comment ${existing.html_url}`);
  } else {
    const { data } = await github.rest.issues.createComment({ owner, repo, issue_number, body });
    core.info(`Created comment ${data.html_url}`);
  }
}

module.exports = run;
module.exports.buildSummary = buildSummary;

// Local test: node .github/scripts/plan-comment.js plan.json staging
if (require.main === module) {
  const [file = 'plan.json', env = 'local'] = process.argv.slice(2);
  console.log(buildSummary(JSON.parse(fs.readFileSync(file, 'utf8')), env, 'local00'));
}
