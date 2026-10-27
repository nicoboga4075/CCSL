# CCSL - Claude Code Status Line

A status line for [Claude Code](https://claude.com/claude-code), written in Bash and tuned for Git Bash on Windows.

It shows, on several lines: the model and its plan, fast mode, the folder, the git branch and its sync with the upstream, the sizes of `CLAUDE.md`, `AGENTS.md` and `MEMORY.md`, the project docs (`README.md`, `SECURITY.md`, `CHANGELOG.md`, `CONTRIBUTING.md`), the pull request, the context usage and tokens, the prompt cache, thinking, effort and output style, the rate limits with their reset times, the session duration, then for the project: Netlify, SonarCloud (quality gate, ratings, coverage, duplication, lines, bugs, vulnerabilities, code smells, technical debt), Snyk, `npm audit`, the versions of the toolchain and the GitLab Runner.

## Requirements

`bash`, `jq`, `git`, `curl`, `perl`; optional, each for its own field: `gh`, `glab`, `node`/`npm`, the Netlify CLI, the Snyk CLI. Slow fields (SonarCloud, Snyk, npm audit, Netlify) refresh in the background into `~/.claude/cache/`, so the status line never waits for the network.

## Install

1. Clone the repository.
2. In `~/.claude/settings.json`:

   ```json
   "statusLine": {
     "type": "command",
     "command": "bash /path/to/CCSL/statusline-command.sh",
     "refreshInterval": 60
   }
   ```

3. Optional: copy `statusline-accounts.example.json` to `~/.claude/statusline-accounts.json` and set the plan of each account (`{"<site>": {"plan": "...", "until": "<ISO date>", "then": "..."}}`; a plan with an `until` date gives way to its `then` plan once that date has passed). That file stays out of the repository.

## Test

```bash
echo '{"model":{"display_name":"Opus"},"workspace":{"current_dir":"'"$PWD"'","project_dir":"'"$PWD"'"}}' | bash statusline-command.sh
```
