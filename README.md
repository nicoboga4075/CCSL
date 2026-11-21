# CCSL - Claude Code Status Line

A status line for [Claude Code](https://claude.com/claude-code), written in Bash and tuned for Git Bash on Windows.

It shows, on several lines: the model and its plan, fast mode, the folder, the git branch and its sync with the upstream, the counts of branches, tags, releases, open pull or merge requests and open issues on the main host only (the one the upstream branch fetches from: GitHub with `gh`, GitLab with `glab`), the sizes of `CLAUDE.md`, `AGENTS.md` and `MEMORY.md`, the project docs (`README.md`, `SECURITY.md`, `CHANGELOG.md`, `CONTRIBUTING.md`), the test frameworks by type (unit, integration, end-to-end), the pull request, the context usage and tokens, the prompt cache, thinking, effort and output style, the rate limits with their reset times, the session duration, then for the project: Netlify, SonarCloud (quality gate, ratings, coverage, duplication, lines, bugs, vulnerabilities, code smells, technical debt), Snyk, `npm audit`, the versions of the toolchain and the GitLab Runner.

## Requirements

`bash`, `jq`, `git`, `curl`, `perl`; optional, each for its own field: `gh`, `glab`, `node`/`npm`, the Netlify CLI, the Snyk CLI. Slow fields (SonarCloud, Snyk, npm audit, Netlify, the repository counts) refresh in the background into `~/.claude/cache/`, so the status line never waits for the network.

## Install

1. Clone the repository, for instance into `~/.claude/status-line`: `git clone https://github.com/nicoboga4075/CCSL.git ~/.claude/status-line`.
2. In `~/.claude/settings.json` (this setup clones it at `~/.claude/status-line`):

   ```json
   "statusLine": {
     "type": "command",
     "command": "bash ~/.claude/status-line/statusline-command.sh",
     "refreshInterval": 60
   }
   ```

3. Optional: copy `statusline-accounts.example.json` to `~/.claude/statusline-accounts.json` and set the plan of each account (`{"<site>": {"plan": "...", "until": "<ISO date>", "then": "..."}}`; a plan with an `until` date gives way to its `then` plan once that date has passed). That file stays out of the repository.

## Keep `/statusline` away from the default script

`/statusline` hands the work to the built-in `statusline-setup` agent, which writes `~/.claude/statusline-command.sh` and points `statusLine` back at it, leaving this repository out. Two deny rules in `~/.claude/settings.json` stop that:

```json
"permissions": {
  "deny": [
    "Agent(statusline-setup)",
    "Edit(~/.claude/statusline-command.sh)"
  ]
}
```

| Rule | What it blocks |
|---|---|
| `Agent(statusline-setup)` | The agent of `/statusline`, so Claude edits `statusline-command.sh` of this repository instead |
| `Edit(~/.claude/statusline-command.sh)` | Creating or editing the default script, with the Edit and Write tools and with Bash commands or redirections that name it |

A line in `~/.claude/CLAUDE.md` says the same to every session: the status line lives in this repository, `statusLine` keeps pointing here, and changes are made, tested and committed here. Remove both rules to go back to the default behaviour.

## Test

```bash
echo '{"model":{"display_name":"Opus"},"workspace":{"current_dir":"'"$PWD"'","project_dir":"'"$PWD"'"}}' | bash statusline-command.sh
```
