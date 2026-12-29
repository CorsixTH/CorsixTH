// Configuration elements.
const label = 'PR:Invalid';
const marker = '<!-- corsixth-pr-validation -->';
const heading = '### Describe what the proposed change does';
const gracePeriodMs = 300000; // equal to 5 minutes

// General feedback strings
const messages = {
  incompleteTemplate: 'Your pull request appears to be incomplete, or the pull request template is malformed. Please use and complete the pull request template in full.',
  missingDescription: 'Your pull request appears to be missing information about what it is doing.',
  aiGenerated: "Your pull request appears to have been submitted by AI, which is not permitted under CorsixTH's contribution policies."
};

// Checkboxes in template that must be complete, along with scoped feedback
const requiredCheckboxes = [
  {
    pattern: /I confirm I have read and followed CorsixTH's Contributing Policy/i,
    message: "You indicated you have not read and followed [CorsixTH's Contributing Policy](https://github.com/CorsixTH/CorsixTH/blob/master/CONTRIBUTING.md). Please consult the document before continuing."
  },
  {
    pattern: /I am present on, or have added myself to the LICENSE\.txt/i,
    message: 'You indicated you are not listed in [CorsixTH\'s LICENSE.txt](https://github.com/CorsixTH/CorsixTH/blob/master/LICENSE.txt). Please add yourself to this file as you wish to be known in a commit to this pull request.'
  },
  {
    pattern: /I confirm this PR contains no AI-generated artwork or visuals/i,
    message: 'You indicated your pull request contains AI-generated artwork or visuals. Please remove or replace them with non-AI-generated work.'
  }
];

const overridePattern = /(^|\s)\/override(?=\s|$)/im;

/**
 * Check whether a contributor has write or higher repository access.
 * @param {object} state - GitHub client, repository details and permission cache.
 * @param {string} login - Contributor's GitHub username.
 * @returns {Promise<boolean>} Whether the contributor may override validation.
 */
async function isAuthorized(state, login) {
  const { github, owner, repo, permissionCache } = state;
  if (permissionCache.has(login)) return permissionCache.get(login);
  let allowed = false;
  try {
    const { data } = await github.rest.repos.getCollaboratorPermissionLevel({
      owner, repo, username: login
    });
    allowed = ['write', 'maintain', 'admin'].includes(data.permission) ||
      data.role_name === 'write' || data.role_name === 'maintain' ||
      data.role_name === 'admin';
  } catch (error) {
    if (error.status !== 404) throw error;
  }
  permissionCache.set(login, allowed);
  return allowed;
}

/**
 * React to override commands on comment changes or when a PR leaves draft.
 * @param {object} state - GitHub client, event context and repository details.
 * @returns {Promise<void>}
 */
async function acknowledgeOverrides(state) {
  const { github, context, owner, repo, number } = state;
  if ((context.eventName === 'issue_comment' &&
       ['created', 'edited'].includes(context.payload.action)) ||
      (context.eventName === 'pull_request_target' &&
       context.payload.action === 'ready_for_review')) {
    const overrideComments = await github.paginate(github.rest.issues.listComments, {
      owner, repo, issue_number: number, per_page: 100
    });
    for (const comment of overrideComments) {
      if (!overridePattern.test(comment.body || '')) continue;
      const reactions = await github.paginate(github.rest.reactions.listForIssueComment, {
        owner, repo, comment_id: comment.id, per_page: 100
      });
      if (reactions.some(reaction => reaction.user.login === 'github-actions[bot]')) {
        continue;
      }
      const allowed = await isAuthorized(state, comment.user.login);
      await github.rest.reactions.createForIssueComment({
        owner, repo, comment_id: comment.id,
        content: allowed ? '+1' : '-1'
      });
    }
  }
}

/**
 * Retrieve PR conversation comments and identify earlier validation reports.
 * @param {object} state - GitHub client and repository details.
 * @returns {Promise<void>} Populates state.comments and state.botComments.
 */
async function loadComments(state) {
  const { github, owner, repo, number } = state;
  state.comments = await github.paginate(github.rest.issues.listComments, {
    owner, repo, issue_number: number, per_page: 100
  });
  state.botComments = state.comments.filter(comment =>
    comment.user.login === 'github-actions[bot]' &&
    (comment.body || '').includes(marker));
}

/**
 * Minimise previous bot validation reports as resolved.
 * @param {object} state - GitHub client and previously identified bot comments.
 * @returns {Promise<void>}
 */
async function minimizeOldComments(state) {
  for (const comment of state.botComments) {
    await state.github.graphql(`
      mutation($id: ID!) {
        minimizeComment(input: {subjectId: $id, classifier: RESOLVED}) {
          minimizedComment { isMinimized }
        }
      }
    `, { id: comment.node_id });
  }
}

/**
 * Remove the invalid label if it appeared on the initially fetched PR.
 * @param {object} state - GitHub client, repository details and initial PR.
 * @returns {Promise<void>}
 */
async function clearLabel(state) {
  const { github, owner, repo, number, pr } = state;
  if (pr.labels.some(l => l.name === label)) {
    await github.rest.issues.removeLabel({ owner, repo, issue_number: number, name: label });
  }
}

/**
 * Find an authorised /override command in PR conversation comments.
 * @param {object} state - Loaded comments and contributor permission cache.
 * @returns {Promise<boolean>} Whether an authorised override exists.
 */
async function hasOverride(state) {
  for (const comment of state.comments) {
    if (overridePattern.test(comment.body || '') &&
        await isAuthorized(state, comment.user.login)) return true;
  }
  return false;
}

/**
 * Clear the invalid label and minimise previous validation reports.
 * @param {object} state - GitHub client and loaded PR information.
 * @returns {Promise<void>}
 */
async function clearValidation(state) {
  await clearLabel(state);
  await minimizeOldComments(state);
}

/**
 * Determine whether a PR is open, non-draft and not marked [WIP].
 * @param {object} pr - Pull request returned by the GitHub API.
 * @returns {boolean} Whether the PR is eligible for validation.
 */
function isEligible(pr) {
  return pr.state === 'open' && !pr.draft && !/\[WIP\]/i.test(pr.title);
}

/**
 * Wait until five minutes after PR creation and fetch its latest state.
 * @param {object} state - GitHub client, repository details and initial PR.
 * @returns {Promise<object>} The refreshed pull request.
 */
async function getLatestPullRequest(state) {
  const { github, owner, repo, number, pr } = state;
  const graceMs = gracePeriodMs - (Date.now() - Date.parse(pr.created_at));
  if (graceMs > 0) await new Promise(resolve => setTimeout(resolve, graceMs));
  const { data: latest } = await github.rest.pulls.get({
    owner, repo, pull_number: number
  });
  return latest;
}

/**
 * Extract checkbox entries and provide presence/checked matching helpers.
 * @param {string} body - Current PR description.
 * @returns {object} Checkbox entries and matching functions.
 */
function getCheckboxes(body) {
  const checkboxes = [...body.matchAll(/^\s*-\s*\[([ xX])\]\s*(.*)$/gm)];
  const checkboxText = m => m[2].replace(/\[([^\]]+)\]\([^)]+\)/g, '$1');
  const present = pattern => checkboxes.some(m => pattern.test(checkboxText(m)));
  const checked = pattern => checkboxes.some(
    m => m[1].toLowerCase() === 'x' && pattern.test(checkboxText(m)));
  return { checkboxes, present, checked };
}

/**
 * Check whether the required PR template structure and entries are present.
 * @param {string} body - Current PR description.
 * @param {object} boxes - Parsed checkbox entries and matching functions.
 * @param {object[]} requirements - Required acknowledgement patterns and messages.
 * @returns {boolean} Whether the template is incomplete or malformed.
 */
function checkTemplate(body, boxes, requirements) {
  const start = body.indexOf(heading);
  return start < 0 || boxes.checkboxes.length === 0 ||
    boxes.checkboxes.every(m => m[1] === ' ') ||
    requirements.some(requirement => !boxes.present(requirement.pattern));
}

/**
 * Check that the PR description contains meaningful change details.
 * @param {string} body - Current PR description.
 * @returns {?string} Validation error, or null if the description is acceptable.
 */
function checkDescription(body) {
  const start = body.indexOf(heading);
  const remainder = body.slice(start + heading.length);
  const end = remainder.search(/<!-- If there are any technical details worth noting|^###?\s/gm);
  const descriptionText = (end < 0 ? remainder : remainder.slice(0, end))
    .replace(/<!--[\s\S]*?-->/g, '').trim();
  if (!descriptionText ||
      descriptionText.split(/\r?\n/).every(line => /^-\s*$/.test(line))) {
    return messages.missingDescription;
  }
  return null;
}

/**
 * Check that each required policy acknowledgement has been selected.
 * @param {object[]} requirements - Required acknowledgement patterns and messages.
 * @param {object} boxes - Parsed checkbox entries and matching functions.
 * @returns {string[]} Error messages for unchecked acknowledgements.
 */
function checkAcknowledgements(requirements, boxes) {
  const errors = [];
  for (const requirement of requirements) {
    if (!boxes.checked(requirement.pattern)) errors.push(requirement.message);
  }
  return errors;
}

/**
 * Detect prohibited AI generation declarations in the PR description.
 * @param {string} body - Current PR description.
 * @returns {?string} Validation error, or null if no signature matches.
 */
function checkAISignatures(body) {
  // GitHub Copilot declarations are permitted.
  const aiSignatures = [
    /🤖\s*Generated with\s*(?:Claude(?:\s+Code)?)/i,
    /Generated with \[Claude Code\]/i,
    /Co-Authored-By:\s*Claude\b/i,
    /Generated by (?:Claude Code|ChatGPT|OpenAI Codex)/i
  ];
  if (aiSignatures.some(pattern => pattern.test(body))) {
    return messages.aiGenerated;
  }
  return null;
}

/**
 * Run all PR template and policy checks, retaining their existing error order.
 * @param {string} body - Current PR description.
 * @returns {string[]} Validation errors; empty if the PR passes.
 */
function validateBody(body) {
  const boxes = getCheckboxes(body);
  if (checkTemplate(body, boxes, requiredCheckboxes)) return [messages.incompleteTemplate];
  const errors = [];
  const descriptionError = checkDescription(body);
  if (descriptionError) errors.push(descriptionError);
  errors.push(...checkAcknowledgements(requiredCheckboxes, boxes));
  const aiError = checkAISignatures(body);
  if (aiError) errors.push(aiError);
  return errors;
}

/**
 * Build the validation report using the original wording and marker.
 * @param {string[]} errors - Reasons the PR failed validation.
 * @returns {string} Markdown report to post on the PR.
 */
function buildNotice(errors) {
  return [
    '### 📜 Pull Request Validation Report',
    '',
    '**Your pull request has been moved to draft.**',
    '',
    "Your submission does not currently meet CorsixTH's contribution requirements.",
    '',
    '**Issues identified:**',
    '',
    ...errors.map(error => `- ${error}`),
    '',
    '**What happens next?**',
    '',
    'Please review and address the comments above, updating your pull request description as required. Mark your pull request ready for review again once complete.',
    '',
    'CorsixTH developers can comment `/override` to bypass these checks.',
    '',
    marker
  ].join('\n');
}

/**
 * Recheck the PR before applying the invalid label, drafting and reporting.
 * @param {object} state - GitHub client and loaded PR information.
 * @param {object} latest - PR version that was validated.
 * @param {string[]} errors - Validation errors to report.
 * @returns {Promise<void>}
 */
async function rejectPullRequest(state, latest, errors) {
  const { github, owner, repo, number } = state;
  // Avoid acting on a PR changed since validation began.
  const { data: current } = await github.rest.pulls.get({
    owner, repo, pull_number: number
  });
  if (current.state !== 'open' || current.draft ||
      (current.body || '') !== (latest.body || '')) return;

  if (!current.labels.some(l => l.name === label)) {
    await github.rest.issues.addLabels({ owner, repo, issue_number: number, labels: [label] });
  }
  await github.graphql(`
    mutation($id: ID!) {
      convertPullRequestToDraft(input: {pullRequestId: $id}) {
        pullRequest { id isDraft }
      }
    }
  `, { id: latest.node_id });

  await minimizeOldComments(state);
  await github.rest.issues.createComment({
    owner, repo, issue_number: number, body: buildNotice(errors)
  });
}

/**
 * Coordinate override handling, PR eligibility and validation outcomes.
 * @param {object} options - Authenticated github client and workflow context.
 * @returns {Promise<void>}
 */
async function main({ github, context }) {
  const state = {
    github, context, owner: context.repo.owner, repo: context.repo.repo,
    number: context.payload.pull_request?.number ?? context.payload.issue?.number,
    permissionCache: new Map()
  };
  const { data: pr } = await github.rest.pulls.get({
    owner: state.owner, repo: state.repo, pull_number: state.number
  });
  state.pr = pr;

  await acknowledgeOverrides(state);
  await loadComments(state);
  if (await hasOverride(state)) return clearValidation(state);
  if (!isEligible(pr)) return;

  const latest = await getLatestPullRequest(state);
  if (!isEligible(latest)) return;
  const body = latest.body || '';
  if (getCheckboxes(body).checked(/This PR contains translation updates only/i)) {
    return clearValidation(state);
  }

  const errors = validateBody(body);
  if (!errors.length) return clearValidation(state);
  await rejectPullRequest(state, latest, errors);
}

module.exports = main;
