#!/usr/bin/env bash
# Status line: model (plan), fast mode, folder, git branch with its sync with the upstream, branches, tags, releases, open pull or merge requests and issues of the main host (GitHub or GitLab), CLAUDE.md, AGENTS.md, MEMORY.md sizes, README.md, SECURITY.md, CHANGELOG.md and CONTRIBUTING.md, test frameworks by type, pull request, context usage and tokens, prompt cache, thinking, effort, output style, rate limits with reset times, session duration and start, SonarCloud status, GitLab Runner state and version
input=$(cat)

# Every field in one jq call (each jq start costs about 80 ms on Windows), as shell-quoted assignments; null and absent fields give empty strings, false stays false
eval "$(echo "$input" | jq -r '
  def v: if . == null then "" else tostring end;
  {
    model: .model.display_name,
    dir: (.workspace.current_dir // .cwd),
    proj: (.workspace.project_dir // .workspace.current_dir // .cwd),
    ctx: .context_window.used_percentage,
    ctx_size: .context_window.context_window_size,
    model_id: .model.id,
    think: (if .thinking.enabled == true then "on" elif .thinking.enabled == false then "off" else null end),
    effort: .effort.level,
    style: .output_style.name,
    fast: .fast_mode,
    five: .rate_limits.five_hour.used_percentage,
    week: .rate_limits.seven_day.used_percentage,
    five_reset: .rate_limits.five_hour.resets_at,
    week_reset: .rate_limits.seven_day.resets_at,
    pr_number: .pr.number,
    pr_state: .pr.review_state,
    cache_warm: .prompt_cache.warm,
    cache_ttl: .prompt_cache.ttl,
    cache_expires: .prompt_cache.expires_at,
    duration_ms: .cost.total_duration_ms,
    transcript: .transcript_path,
    version: .version,
    repo_name: (if .workspace.repo.name then "\(.workspace.repo.owner)/\(.workspace.repo.name)" else null end),
    repo_url: (if .workspace.repo.name then "https://\(.workspace.repo.host // "github.com")/\(.workspace.repo.owner)/\(.workspace.repo.name)" else null end),
    pr_url: .pr.url
  } | to_entries[] | "\(.key)=\(.value | v | @sh)"')"

# Plan from the stored claude.ai login (only the subscription fields are read): pro gives Pro, max with a default_claude_max_5x tier gives Max 5x
plan=$(jq -r '.claudeAiOauth // empty | (.subscriptionType // "") as $s | (.rateLimitTier // "" | capture("max_(?<m>[0-9]+x)")?.m // "") as $m | if $s == "" then empty else ($s[0:1] | ascii_upcase) + $s[1:] + (if $m != "" then " " + $m else "" end) end' ~/.claude/.credentials.json 2>/dev/null)

folder=""
root=""
sync_state=""
nl_id=""
lv_id=""
branch=""
if [ -n "$dir" ]; then
  folder=$(basename "$dir")
  # Skip optional locks so the status line never blocks git
  branch=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" symbolic-ref --short HEAD 2>/dev/null || GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-parse --short HEAD 2>/dev/null)
  # Commits only on the upstream branch (behind) and only local (ahead), as of the last fetch, empty when the branch has no upstream
  counts=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-list --left-right --count '@{u}...HEAD' 2>/dev/null)
  sync=""
  # Name of the upstream branch on the remote, origin/main giving main, for the GitHub links
  upstream=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-parse --abbrev-ref '@{u}' 2>/dev/null); remote_branch=${upstream#*/}
  # Links follow the fetch URL of the upstream remote, the one the sync state is measured against, since Claude Code may name the repository after a push URL (GitLab for this origin)
  fetch_url=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" remote get-url "${upstream%%/*}" 2>/dev/null | sed -E 's#^git@([^:]+):#https://\1/#; s#^ssh://git@#https://#; s#\.git$##')
  [ -n "$upstream" ] && [ -n "$fetch_url" ] && repo_url=$fetch_url
  if [ -n "$branch" ]; then
    behind=${counts%%[[:space:]]*}; ahead=${counts##*[[:space:]]}
    # No upstream branch, in grey
    if [ -z "$counts" ]; then sync=$(printf '\033[38;2;140;140;140m%s\033[0m' "no upstream")
    # Same commits on both sides, in green
    elif [ "$ahead" -eq 0 ] && [ "$behind" -eq 0 ]; then sync=$(printf '\033[92m%s\033[0m' "✓ synced")
    # Diverged, commits on both sides, in red
    elif [ "$ahead" -gt 0 ] && [ "$behind" -gt 0 ]; then sync=$(printf '\033[91m↑%s ↓%s diverged\033[0m' "$ahead" "$behind")
    # Local commits to push, in yellow
    elif [ "$ahead" -gt 0 ]; then sync=$(printf '\033[93m↑%s to push\033[0m' "$ahead")
    # Remote commits to pull, in cyan
    else sync=$(printf '\033[96m↓%s to pull\033[0m' "$behind"); fi
  fi
  # Sync state alone, before the commit is added to it, for the compact status line
  sync_state=$sync
  # Repository root, for the size of its files
  [ -n "$branch" ] && root=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)
fi

# Text as a clickable OSC 8 link (Ctrl+click), plain text when there is no URL
link() { if [ -n "$1" ]; then printf '\033]8;;%s\a%s\033]8;;\a' "$1" "$2"; else printf '%s' "$2"; fi; }
# Text in bright white, for the Claude Code version, the folder, site and local site addresses of line 1 and the application, author and host of line 2, the repository name, which Claude Code would otherwise dim like any text without a colour
white() { printf '\033[97m%s\033[0m' "$1"; }

# Account plans from ~/.claude/statusline-accounts.json, kept by hand since most sites give no plan to a script without a login: {"<site>": {"plan": "...", "until": "<ISO date>", "then": "..."}}, where a plan with an until date (a cancelled subscription still running) gives way to its then plan once that date has passed
acc_file="$HOME/.claude/statusline-accounts.json"
eval "$(jq -r --arg now "$(date +%Y-%m-%dT%H:%M)" 'to_entries[] | .key as $k | .value as $v | (if ($v.until // "") != "" and $now >= $v.until then $v.then // "" else $v.plan // "" end) as $p | "acc_\($k)=\($p | @sh)"' "$acc_file" 2>/dev/null | tr -d '\r')"
# Plan between brackets after the name, in blue whatever it is, its end date left out; the Claude Code plan on line 1 keeps Claude's orange
plan() {
  local p
  eval "p=\${acc_$1:-}"
  [ -n "$p" ] && printf ' \033[94m(%s)\033[0m' "$p"
}

# file:/// URL of a local path, with forward slashes and spaces encoded
# Done in bash without cygpath, since every process started costs about 50 ms on Windows: /c/x and C:\x both give C:/x
file_url() {
  p=${1//\\//}
  [[ $p =~ ^/([a-zA-Z])/(.*)$ ]] && p="${BASH_REMATCH[1]^^}:/${BASH_REMATCH[2]}"
  p=${p// /%20}; printf 'file:///%s' "${p#/}"
}

# Size in Ko with one decimal from 1024 bytes, in bytes below, in bash arithmetic for the same reason
human_size() { if [ "$1" -ge 1024 ]; then t=$(( $1 * 10 / 1024 )); size="$(( t / 10 )).$(( t % 10 ))Ko"; else size="$1o"; fi; }

# Append a field to the current line; fields are joined by a unit separator, turned into " | " at the end by the wrapping, so a line too wide for the terminal breaks between two fields
line=""
add() { if [ -n "$line" ]; then line="$line"$'\x1f'"$1"; else line="$1"; fi; }

# Close the current line, skipped when it has no field
out=""
newline() { [ -n "$line" ] && out="${out:+$out
}$line"; line=""; }

# Text coloured by the 10% band of a percentage, on a truecolor gradient from green (0-9%) through yellow to red (90% and more)
grad() {
  b=$(( $1 / 10 )); [ "$b" -gt 9 ] && b=9; [ "$b" -lt 0 ] && b=0
  t=$(( b * 100 / 9 ))
  if [ "$t" -le 50 ]; then r=$(( 255 * t / 50 )); g=200
  else r=255; g=$(( 200 * (100 - t) / 50 )); fi
  printf '\033[38;2;%d;%d;0m%s\033[0m' "$r" "$g" "$2"
}

# Rounded percentage coloured on the gradient
pct() { p=$(printf '%.0f' "$1"); grad "$p" "$p%"; }

# Label, line count against 200 lines and size against 25 Ko, the limits Anthropic gives in code.claude.com/docs/en/memory (200 lines for CLAUDE.md, 200 lines or 25 Ko loaded from MEMORY.md)
md_size() {
  # Lines and bytes in one wc call
  read -r n s _ < <(wc -lc < "$1")
  human_size "$s"
  printf '%s %s (%s)' "$(link "$(file_url "$1")" "$2")" "$(grad $(( n * 100 / 200 )) "$n/200l.")" "$(grad $(( s * 100 / 25600 )) "$size")"
}

# Project CLAUDE.md, at the root or in .claude/, dimmed, without the words not used, when the project has none
claude_md="$(printf '\033[2m%s\033[0m' "CLAUDE.md")"
[ -z "$proj" ] && claude_md=""
has_claude_md=""
for f in "$proj/CLAUDE.md" "$proj/.claude/CLAUDE.md"; do
  if [ -n "$proj" ] && [ -f "$f" ]; then claude_md=$(md_size "$f" CLAUDE.md); has_claude_md=1; break; fi
done

# Project AGENTS.md, at the root or in .claude/, with the same 200-line target since Claude reads it as project instructions, dimmed, without the words not used, when the project has none
agents_md="$(printf '\033[2m%s\033[0m' "AGENTS.md")"
[ -z "$proj" ] && agents_md=""
for f in "$proj/AGENTS.md" "$proj/.claude/AGENTS.md"; do
  if [ -n "$proj" ] && [ -f "$f" ]; then
    agents_md=$(md_size "$f" AGENTS.md)
    # Project instructions setting of the built-in plugin that reads AGENTS.md, under its current or pre-2.1.285 ID, claude-md-or-agents-md when unset
    mode=$(jq -r '.pluginConfigs | (.["cc-plugin-agents-md@builtin"] // .["agents-md@builtin"]) | .options.instructionFiles // empty' ~/.claude/settings.json 2>/dev/null)
    mode=${mode:-claude-md-or-agents-md}
    # Read alongside CLAUDE.md, read because there is no CLAUDE.md, otherwise ignored by Claude and dimmed
    if [ "$mode" = claude-md-and-agents-md ] || { [ "$mode" = claude-md-or-agents-md ] && [ -z "$has_claude_md" ]; }; then :
    else agents_md="$(printf '\033[2m%s\033[0m' "$(link "$(file_url "$f")" "AGENTS.md")")"; fi
    break
  fi
done

# Auto memory MEMORY.md of the project, in ~/.claude/projects/ under the project path with every character other than a letter or digit turned into a dash, dimmed, without the words not used, when the project has none
memory_md=""
if [ -n "$proj" ]; then
  memory_md="$(printf '\033[2m%s\033[0m' "MEMORY.md")"
  f="$HOME/.claude/projects/$(printf '%s' "$proj" | sed 's/[^A-Za-z0-9]/-/g')/memory/MEMORY.md"
  [ -f "$f" ] && memory_md=$(md_size "$f" MEMORY.md)
fi

# Reset time from epoch seconds in light grey: time only for the 5-hour window, day and time for the 7-day one
reset() { [ -n "$1" ] && printf ' \033[38;2;140;140;140m↻ %s\033[0m' "$(date -d "@$1" "$2" 2>/dev/null)"; }

# Token count in k below a million, in M from a million
tokens() { awk -v n="$1" 'BEGIN { if (n >= 1000000) printf "%gM", n / 1000000; else if (n >= 1000) printf "%dk", n / 1000; else printf "%d", n }'; }

# Pull request of the branch, coloured by review state: approved green, changes requested red, pending yellow, draft grey
pr=""
if [ -n "$pr_number" ]; then
  case "$pr_state" in
    approved) pr=$(printf '\033[92m🔀 PR #%s ✓ approved\033[0m' "$pr_number") ;;
    changes_requested) pr=$(printf '\033[91m🔀 PR #%s ✗ changes requested\033[0m' "$pr_number") ;;
    pending) pr=$(printf '\033[93m🔀 PR #%s ⋯ review pending\033[0m' "$pr_number") ;;
    draft) pr=$(printf '\033[38;2;140;140;140m🔀 PR #%s draft\033[0m' "$pr_number") ;;
    *) pr="🔀 PR #$pr_number" ;;
  esac
  pr=$(link "$pr_url" "$pr")
fi

# Prompt cache, with only its state coloured (warm in green, cold in red), then in white the minutes left out of its lifetime (1h on a Claude subscription), 0 min once cold
cache=""
left=0
# Minutes left, rounded up, from the expiry Claude Code set at the last API response
[ "$cache_warm" = true ] && [ -n "$cache_expires" ] && left=$(( (cache_expires - $(date +%s) + 59) / 60 ))
# Warm as of the last response but already past its expiry during a pause counts as cold
[ "$cache_warm" = true ] && [ -n "$cache_expires" ] && [ "$left" -le 0 ] && { cache_warm=false; left=0; }
# Laid out as cache: state (minutes left) [TTL:1h]
if [ "$cache_warm" = true ]; then
  cache=$(printf '🧊 cache: \033[92m✓ warm\033[0m')
elif [ "$cache_warm" = false ]; then
  cache=$(printf '🧊 cache: \033[91m✗ cold\033[0m')
fi
# Minutes left coloured on the gradient by how much of the lifetime has gone, green when fresh and red near expiry, then the lifetime in white
if [ -n "$cache" ] && [ -n "$cache_ttl" ]; then
  case "$cache_ttl" in *h) ttl_min=$(( ${cache_ttl%h} * 60 )) ;; *m) ttl_min=${cache_ttl%m} ;; *) ttl_min=60 ;; esac
  gone=$(( (ttl_min - left) * 100 / ttl_min ))
  cache="$cache $(printf '\033[38;2;140;140;140m(\033[0m%s\033[38;2;140;140;140m)\033[0m' "$(grad "$gone" "$left min left")") $(printf '\033[38;2;140;140;140m[TTL:%s]\033[0m' "$cache_ttl")"
fi

# Session duration from milliseconds, in hours and minutes from an hour, in minutes below
duration=""
if [ -n "$duration_ms" ]; then
  m=$(( duration_ms / 60000 ))
  if [ "$m" -ge 60 ]; then duration="$(( m / 60 ))h$(printf '%02d' $(( m % 60 )))"; else duration="${m} min"; fi
fi

# Netlify state of the project's linked site (.netlify/state.json): the last production deploy and the deploy the site publishes, cached and refreshed in the background once a minute through the API with the Netlify CLI login, so the status line never waits on the network
netlify=""
nl_site=""
site_id=""
[ -n "$proj" ] && [ -f "$proj/.netlify/state.json" ] && site_id=$(jq -r '.siteId // empty' "$proj/.netlify/state.json" 2>/dev/null)
if [ -n "$site_id" ]; then
  nl_file="$HOME/.claude/cache/statusline-netlify-$site_id.json"
  if [ ! -f "$nl_file" ] || [ -n "$(find "$nl_file" -mmin +1 2>/dev/null)" ]; then
    mkdir -p "$HOME/.claude/cache"
    (
      cfg="${APPDATA:-$HOME/AppData/Roaming}/netlify/Config/config.json"
      [ -f "$cfg" ] || cfg="$HOME/.config/netlify/config.json"
      tok=$(jq -r '.userId as $u | .users[$u].auth.token // empty' "$cfg" 2>/dev/null)
      [ -n "$tok" ] || exit 0
      api="https://api.netlify.com/api/v1/sites/$site_id"
      # The answers go to files read with --slurpfile, never on the jq command line: the deploys alone pass 24 KB, and Windows refuses a command line over about 32 KB (Argument list too long), which left the cache stale
      tmp=$(mktemp -d) || exit 0
      trap 'rm -rf "$tmp"' EXIT
      curl -sf -m 10 -H "Authorization: Bearer $tok" -o "$tmp/site" "$api" || exit 0
      curl -sf -m 10 -H "Authorization: Bearer $tok" -o "$tmp/deploys" "$api/deploys?per_page=10" || exit 0
      # Team accounts, for the plan (type_name) of the one that owns the site; an empty list when the call fails
      curl -sf -m 10 -H "Authorization: Bearer $tok" -o "$tmp/accounts" "https://api.netlify.com/api/v1/accounts" || echo "[]" > "$tmp/accounts"
      # Latest production deploy, so branch and pull request previews never stand for the site, and the published one with its lock; only the fields shown, so no deploy secret such as skew_protection_token lands in the cache, written to a temporary file then moved so a reader never sees half a file
      jq -n --slurpfile s "$tmp/site" --slurpfile d "$tmp/deploys" --slurpfile a "$tmp/accounts" '
        def pick: { id, state, commit: ((.commit_ref // "")[0:7]), time: (.published_at // .created_at) };
        $s[0] as $s | $d[0] as $d | $a[0] as $a |
        { admin_url: $s.admin_url, site_url: ($s.ssl_url // $s.url),
          plan: ([$a[] | select(.slug == $s.account_slug) | .type_name][0] // null),
          last: ([$d[] | select(.context == "production")][0] // null | if . then pick else null end),
          live: ($s.published_deploy // null | if . then pick + { locked: (.locked == true) } else null end) }' > "$nl_file.tmp" && mv "$nl_file.tmp" "$nl_file"
    ) >/dev/null 2>&1 &
  fi
  if [ -f "$nl_file" ]; then
    eval "$(jq -r '{nl_admin: .admin_url, nl_site: .site_url, nl_plan: .plan, nl_id: .last.id, nl_state: .last.state, nl_commit: .last.commit, nl_time: .last.time, lv_id: .live.id, lv_commit: .live.commit, lv_time: .live.time, lv_locked: .live.locked} | to_entries[] | "\(.key)=\(.value // "" | tostring | @sh)"' "$nl_file" 2>/dev/null)"
    # Short hash linked to its deploy page in the Netlify app, then the local time, in light grey
    nl_details() {
      local c="" w=""
      [ -n "$2" ] && c=$(link "${nl_admin:+$nl_admin/deploys/$1}" "$2")
      [ -n "$3" ] && w=$(date -d "$3" '+%d/%m %H:%M' 2>/dev/null)
      [ -n "$c$w" ] && printf ' \033[38;2;140;140;140m(%s)\033[0m' "$c${w:+${c:+, }$w}"
    }
    # The last production deploy is the live one: live in green
    if [ -n "$nl_id" ] && [ "$nl_id" = "$lv_id" ]; then
      st="$(printf '\033[92m✓ live\033[0m')$(nl_details "$lv_id" "$lv_commit" "$lv_time")"
    else
      # Otherwise its own state first: ready but not live in yellow (publishing locked), building steps in yellow, error in red, anything else in grey
      case "$nl_state" in
        "") st="" ;;
        ready) st=$(printf '\033[93m✓ ready, not live\033[0m') ;;
        new|pending_review|enqueued|building|uploading|uploaded|preparing|prepared|processing|processed) st=$(printf '\033[93m⋯ %s\033[0m' "$nl_state") ;;
        error|failed|rejected) st=$(printf '\033[91m✗ %s\033[0m' "$nl_state") ;;
        *) st=$(printf '\033[38;2;140;140;140m%s\033[0m' "$nl_state") ;;
      esac
      [ -n "$st" ] && st="$st$(nl_details "$nl_id" "$nl_commit" "$nl_time")"
      # Then the deploy still online, so a failed or running build never hides what visitors see
      [ -n "$lv_id" ] && st="${st:+$st | }live:$(nl_details "$lv_id" "$lv_commit" "$lv_time")"
    fi
    # Publishing locked on the live deploy, in yellow
    [ "$lv_locked" = true ] && st="$st $(printf '\033[93m🔒 locked\033[0m')"
    # Gap between the live commit and the local HEAD, in yellow between brackets: the version online (package.json at that commit, plus the commits since its tag) and how many commits it is behind or ahead of the repository, or a warning when that commit is not in the local repository
    if [ -n "$lv_commit" ] && [ -n "$branch" ]; then
      lv_full=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-parse --verify -q "$lv_commit^{commit}" 2>/dev/null)
      if [ -z "$lv_full" ]; then
        st="$st $(printf '\033[93m[live commit not in the local repository]\033[0m')"
      elif [ "$lv_full" != "$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-parse HEAD 2>/dev/null)" ]; then
        lv_v=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" show "$lv_full:package.json" 2>/dev/null | sed -n 's/^  "version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
        lv_since=""; [ -n "$lv_v" ] && lv_since=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-list --count "v$lv_v..$lv_full" 2>/dev/null)
        read -r lv_ahead lv_behind < <(GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-list --left-right --count "$lv_full...HEAD" 2>/dev/null)
        lv_gap=""
        [ "${lv_behind:-0}" != 0 ] && lv_gap="$lv_behind behind"
        [ "${lv_ahead:-0}" != 0 ] && lv_gap="${lv_gap:+$lv_gap, }$lv_ahead ahead"
        lv_label="${lv_v:+v$lv_v${lv_since:++$lv_since}}"
        [ "$lv_since" = 0 ] && lv_label="v$lv_v"
        st="$st $(printf '\033[93m[%s]\033[0m' "${lv_label}${lv_label:+${lv_gap:+, }}$lv_gap")"
      fi
    fi
    # Plan of the team from the API, else from the accounts file, in blue between brackets after the name
    [ -n "$nl_plan" ] && acc_netlify=$nl_plan
    [ -n "$st" ] && netlify="$(white Netlify)$(plan netlify): $st"
  fi
fi

# Session start from the earliest timestamp of the transcript, since the duration only counts running time and leaves out pauses between resumes; local time, with the day when it was not today
started=""
if [ -n "$transcript" ] && [ -f "$transcript" ]; then
  # Earliest timestamp, not the first line's: a resumed session starts a new transcript whose first line carries the resume time before the copied history
  first=$(grep -o '"timestamp":"[^"]*"' "$transcript" 2>/dev/null | sort | head -1 | cut -d'"' -f4)
  if [ -n "$first" ]; then
    if [ "$(date -d "$first" +%F 2>/dev/null)" = "$(date +%F)" ]; then started=$(date -d "$first" '+%H:%M' 2>/dev/null)
    else started=$(date -d "$first" '+%d/%m %H:%M' 2>/dev/null); fi
  fi
fi
# Line 1: Claude Code version, folder and site address; every field after the version starts with an emoji icon, emojis being the only icons terminal fonts have without a Nerd Font
# Preceded by ✻, the star Claude Code shows in its welcome banner, in Claude's orange (#D97757); a terminal cannot enlarge one character, so two spaces after this one-column star line Claude Code up with the text after the two-column emojis of the next lines
# Plan in the same orange as the logo
[ -n "$version" ] && add "$(printf '\033[38;2;217;119;87m✻\033[0m')  $(white "Claude Code $version")${plan:+ $(printf '\033[38;2;217;119;87m(%s)\033[0m' "$plan")}"
# Current folder between the version and the model, with forward slashes and the home folder shortened to ~, linked to the folder
if [ -n "$dir" ]; then
  path=${dir//\\//}
  home=$(file_url "$HOME"); home=${home#file:///}; home=${home//%20/ }
  case "$path" in "$home"*) path="~${path#"$home"}" ;; esac
  add "📁 $(link "$(file_url "$dir")" "$(white "$path")")"
fi
# Netlify site address after the folder, without its scheme, linked to the site
# Project version from package.json in bold yellow, the colour of (public) after the repository name, followed in the same yellow by the commits made since its git tag when there is one
proj_version=""; proj_author=""
if [ -n "$proj" ] && [ -f "$proj/package.json" ]; then
  # Version and author (a string, or an object with a name) in one jq call
  IFS='|' read -r v proj_author < <(jq -r '"\(.version // "")|\(.author | if type == "object" then .name // "" else . // "" end)"' "$proj/package.json" 2>/dev/null | tr -d '\r')
  if [ -n "$v" ]; then
    since=""
    [ -n "$branch" ] && since=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-list --count "v$v..HEAD" 2>/dev/null)
    proj_version=" $(printf '\033[1;93mv%s\033[0m' "$v")"
    [ -n "$since" ] && [ "$since" != 0 ] && proj_version="$proj_version$(printf '\033[93m+%s\033[0m' "$since")"
  fi
fi
# Application name, the og:title of the home page: the title of the front matter of index_<defaultLang>.html (base.njk puts it in og:title), the default language read from config.defaultLang of package.json, else the first index_*.html
app_title=""
if [ -n "$proj" ]; then
  app_lang=$(sed -n 's/^[[:space:]]*"defaultLang"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$proj/package.json" 2>/dev/null | head -n 1)
  app_index="$proj/index_$app_lang.html"
  [ -f "$app_index" ] || app_index=$(ls "$proj"/index_*.html 2>/dev/null | head -n 1)
  [ -n "$app_index" ] && app_title=$(sed -n '1,/^---[[:space:]]*$/{ /^---/!p }' "$app_index" | sed -n 's/^title:[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}[[:space:]]*$/\1/p' | head -n 1 | tr -d '\r')
  # An empty home title gives way to the name of package.json, which base.njk then puts in og:title (as og:site_name)
  [ -z "$app_title" ] && app_title=$(jq -r '.name // empty' "$proj/package.json" 2>/dev/null | tr -d '\r')
fi
[ -n "$nl_site" ] && add "🌐 $(link "$nl_site" "$(white "${nl_site#https://}")")"
# Local site after the online one, for a project with dev-watch.js: the browser-sync address (port of [dev] in netlify.toml) linked, whether it is listening, then between brackets the other ports of npm run dev, the netlify dev proxy (the free port dev-watch.js writes to .netlify/dev-proxy-port while it runs) and its static server (staticServerPort of netlify.toml), and any other port the processes behind them listen on, such as the functions server
if [ -n "$proj" ] && [ -f "$proj/dev-watch.js" ]; then
  dev_site=$(sed -n 's/^[[:space:]]*port[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p' "$proj/netlify.toml" 2>/dev/null | head -n 1)
  dev_proxy=$(tr -dc '0-9' < "$proj/.netlify/dev-proxy-port" 2>/dev/null)
  dev_static=$(sed -n 's/^[[:space:]]*staticServerPort[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p' "$proj/netlify.toml" 2>/dev/null | head -n 1)
  if [ -n "$dev_site" ]; then
    # Listening TCP ports with their process, as "<port> <pid>" lines, IPv4 and IPv6 alike
    listen=$(netstat -ano -p tcp 2>/dev/null; netstat -ano -p tcpv6 2>/dev/null)
    listen=$(printf '%s\n' "$listen" | tr -d '\r' | awk '$1 == "TCP" && $4 == "LISTENING" { n = split($2, a, ":"); print a[n], $5 }' | sort -u)
    pid_of() { printf '%s\n' "$listen" | awk -v p="$1" '$1 == p { print $2; exit }'; }
    # A port in green with a check when it listens, otherwise dimmed with a cross
    port_state() { if [ -n "$(pid_of "$2")" ]; then printf '\033[92m%s:%s ✓\033[0m' "$1" "$2"; else printf '\033[2m%s:%s ✗\033[0m' "$1" "$2"; fi; }
    # The site port with a check or a cross only, without the words listening or not listening, so the field fits on line 1 after the online address
    if [ -n "$(pid_of "$dev_site")" ]; then dev_state=$(printf '\033[92m✓\033[0m'); else dev_state=$(printf '\033[2m✗\033[0m'); fi
    dev_ports=""
    [ -n "$dev_proxy" ] && dev_ports="$(port_state proxy "$dev_proxy")"
    [ -n "$dev_static" ] && dev_ports="${dev_ports:+$dev_ports }$(port_state static "$dev_static")"
    # Other ports of the processes that hold the known ones, in yellow
    dev_pids=$(for p in $dev_site $dev_proxy $dev_static; do pid_of "$p"; done | sort -u)
    dev_other=""
    if [ -n "$dev_pids" ]; then
      dev_other=$(printf '%s\n' "$listen" | awk -v pids=" $(echo $dev_pids) " -v known=" $dev_site $dev_proxy $dev_static " 'index(pids, " " $2 " ") && !index(known, " " $1 " ") { print $1 }' | sort -un | paste -sd, -)
    fi
    [ -n "$dev_other" ] && dev_ports="${dev_ports:+$dev_ports }$(printf '\033[93mother:%s\033[0m' "$dev_other")"
    add "🏠 $(link "http://localhost:$dev_site/" "$(white "localhost:$dev_site")") $dev_state${dev_ports:+ [$dev_ports]}"
  fi
fi
# Application name (og:title of the home page) then version of the project, then by in light grey and the author of package.json (the meta author of base.njk), then hosted on in light grey and the Netlify plan and deploy state, between the site address and the languages, with the commits since its tag
[ -n "$app_title$proj_version" ] && add "🔖${app_title:+ $(white "$app_title")}$proj_version${proj_author:+ $(printf '\033[38;2;140;140;140mby\033[0m') $(white "$proj_author")}${netlify:+${proj_author:+,} $(printf '\033[38;2;140;140;140mhosted on\033[0m') $netlify}"
# Languages of the site after its address, the codes declared in config.locales of the project's package.json, without their locales
if [ -n "$proj" ] && [ -f "$proj/package.json" ]; then
  IFS='|' read -r lang_codes lang_locales lang_default lang_author < <(jq -r '.config | (.locales // {}) as $l | select(($l | length) > 0) | "\($l | keys_unsorted | join(" "))|\($l | map(.) | join(", "))|\(.defaultLang // "")|\(.authorLang // "")"' "$proj/package.json" 2>/dev/null)
  # jq ends its lines with CR LF on Windows: drop the CR left on the last field
  lang_author=${lang_author%$'\r'}
  if [ -n "$lang_codes" ]; then
    langs=""
    for code in $lang_codes; do
      # Language code in white, the star (default language of the site, config.defaultLang, the one / redirects to) or the pen (author's language, config.authorLang) after it
      label=$code
      [ "$code" = "$lang_default" ] && label="${label}★"
      [ "$code" = "$lang_author" ] && label="${label}✎"
      label=$(white "$label")
      langs="${langs:+$langs, }$label"
    done
    add "🌍 $langs"
  fi
fi
# IDE after the languages, only when Claude Code runs inside one, its name then its version, without a colour
ide_name=""; ide_ver=""
# VS Code and its forks, in their terminal (TERM_PROGRAM) or their extension (entrypoint): the name from the executable git asks passwords through, the version from TERM_PROGRAM_VERSION, else from code --version cached for a day
if [ "$TERM_PROGRAM" = vscode ] || [ "$CLAUDE_CODE_ENTRYPOINT" = claude-vscode ]; then
  case "$(basename "${VSCODE_GIT_ASKPASS_NODE:-}" | tr '[:upper:]' '[:lower:]')" in
    cursor*) ide_name=Cursor ;;
    windsurf*) ide_name=Windsurf ;;
    *) ide_name="VS Code" ;;
  esac
  ide_ver=$TERM_PROGRAM_VERSION
  if [ -z "$ide_ver" ]; then
    ide_file="$HOME/.claude/cache/statusline-ide-vscode"
    if [ ! -s "$ide_file" ] || [ -n "$(find "$ide_file" -mmin +1440 2>/dev/null)" ]; then
      mkdir -p "$HOME/.claude/cache"; code --version 2>/dev/null | head -n 1 | tr -d '\r' > "$ide_file"
    fi
    ide_ver=$(cat "$ide_file" 2>/dev/null)
  fi
# JetBrains IDEs, in their terminal: the running IDE found among the Windows processes, preferring the one Claude Code is connected to (ideName of its lock file in ~/.claude/ide), with the name and version of its product-info.json, cached for 10 minutes
elif [[ "$TERMINAL_EMULATOR" == JetBrains* ]] || [[ "$CLAUDE_CODE_ENTRYPOINT" == *jetbrains* ]]; then
  ide_file="$HOME/.claude/cache/statusline-ide-jetbrains"
  if [ ! -s "$ide_file" ] || [ -n "$(find "$ide_file" -mmin +10 2>/dev/null)" ]; then
    mkdir -p "$HOME/.claude/cache"
    ide_lock=$(cat "$HOME"/.claude/ide/*.lock 2>/dev/null | jq -r '.ideName // empty' 2>/dev/null | head -n 1 | tr -d '\r')
    ide_found=""
    while IFS= read -r ide_exe; do
      ide_info="$(dirname "$(dirname "$(cygpath -u "$ide_exe" 2>/dev/null)")")/product-info.json"
      [ -f "$ide_info" ] || continue
      ide_line=$(jq -r '"\(.name)|\(.version)"' "$ide_info" 2>/dev/null | tr -d '\r')
      [ -z "$ide_found" ] && ide_found=$ide_line
      [ -n "$ide_lock" ] && [ "${ide_line%%|*}" = "$ide_lock" ] && { ide_found=$ide_line; break; }
    done < <(ps -W 2>/dev/null | grep -oE '[A-Za-z]:[\].*[\]bin[\][A-Za-z]+64[.]exe' | sort -u)
    printf '%s' "$ide_found" > "$ide_file"
  fi
  IFS='|' read -r ide_name ide_ver < "$ide_file"
  [ -z "$ide_name" ] && ide_name=JetBrains
fi
[ -n "$ide_name" ] && add "💻 ide: $ide_name${ide_ver:+ $(printf '%s' "$ide_ver")}"
newline

# Line 2: model and how it answers
# Model in Claude's orange, like the logo and the plan
[ -n "$model" ] && add "🧠 $(printf '\033[38;2;217;119;87m%s\033[0m' "$model")"
# Fast mode, on and off in the default colour
if [ "$fast" = true ]; then add "⚡ fast:on"
elif [ "$fast" = false ]; then add "⚡ fast:off"; fi
[ -n "$think" ] && add "💭 think:$think"
[ -n "$effort" ] && add "🎯 effort:$effort"
# Output style, followed in grey by the number of other styles /output-style offers: the built-in ones listed in code.claude.com/docs/en/output-styles, then custom ones from ~/.claude/output-styles and the project's .claude/output-styles (frontmatter name, or file name)
if [ -n "$style" ]; then
  styles="Default
Proactive
Concise
Explanatory
Learning"
  for f in "$HOME"/.claude/output-styles/*.md "$proj"/.claude/output-styles/*.md; do
    [ -f "$f" ] || continue
    n=$(sed -n '1,/^---$/{ s/^name:[[:space:]]*//p; }' "$f" | head -1 | tr -d '"'"'"'\r')
    styles="$styles
${n:-$(basename "$f" .md)}"
  done
  # Current style spelled as in the list, so default shows as Default
  style=$(printf '%s\n' "$styles" | awk -v cur="$style" 'tolower($0) == tolower(cur) { print; f = 1; exit } END { if (!f) print cur }')
  others=$(printf '%s\n' "$styles" | awk -v cur="$style" 'tolower($0) != tolower(cur) && !seen[tolower($0)]++' | paste -sd, -)
  # A terminal has no tooltip, but Windows Terminal shows a link's URL on hover: the style name links to the output styles documentation with the other styles in the query string, so hovering it shows them and Ctrl+click opens the page
  add "🎨 output:$(link "https://code.claude.com/docs/en/output-styles${others:+?other=${others// /%20}}" "$style")"
fi
# Usage limits of the plan after the output style, on the model line
# Both windows in one field after a single icon, separated by a space
limits=""
[ -n "$five" ] && limits="5h:$(pct "$five")$(reset "$five_reset" +%H:%M)"
[ -n "$week" ] && limits="${limits:+$limits }7d:$(pct "$week")$(reset "$week_reset" '+%d/%m %H:%M')"
[ -n "$limits" ] && add "📈 $limits"
# Two spaces after the clock, which terminals often draw two columns wide over the first one; session duration and start in light grey, after the usage limits at the end of line 2
[ -n "$duration" ] && add "⏱  $duration${started:+ $(printf '\033[38;2;140;140;140m(since %s)\033[0m' "$started")}"
newline

# Line 3: repository, current folder, branch and pull request
# Repository as owner/name from the origin remote, or the folder name without one
repo=${repo_name:-$folder}
# Visibility of a GitHub repository from a cache file, refreshed in the background by gh once a day so the status line never waits on the network
visibility=""
if [ -n "$repo_name" ] && command -v gh >/dev/null 2>&1; then
  vis_file="$HOME/.claude/cache/statusline-visibility-${repo_name//\//_}"
  [ -f "$vis_file" ] && visibility=$(cat "$vis_file")
  if [ ! -f "$vis_file" ] || [ -n "$(find "$vis_file" -mmin +1440 2>/dev/null)" ]; then
    mkdir -p "$HOME/.claude/cache"
    ( v=$(gh api "repos/$repo_name" --jq .visibility 2>/dev/null) && [ -n "$v" ] && printf '%s' "$v" > "$vis_file" ) >/dev/null 2>&1 &
  fi
fi
# Public in yellow as a reminder that everything pushed is visible, private and internal in green
case "$visibility" in
  public) visibility=$(printf ' \033[93m(public)\033[0m') ;;
  private|internal) visibility=$(printf ' \033[92m(%s)\033[0m' "$visibility") ;;
  *) visibility="" ;;
esac
# One icon per host among the remotes, each linked to the repository there: 🐱 for GitHub (its Octocat is a cat) and 🦊 for GitLab, since terminal fonts have no logo of either without a Nerd Font
hosts=""
if [ -n "$branch" ]; then
  remotes=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" remote -v 2>/dev/null | awk '{ print $2 }' | sort -u)
  # Remote URL as an https page, from https or git@host:owner/name form, without .git
  web() { printf '%s\n' "$remotes" | grep -m1 "$1" | sed -E 's#^git@([^:]+):#https://\1/#; s#^ssh://git@#https://#; s#\.git$##'; }
  gh_url=$(web 'github\.com'); gl_url=$(web 'gitlab\.com')
  head_sha=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-parse HEAD 2>/dev/null)
  # Per host, the best state among the remotes that fetch from or push to it (origin pushes to both hosts, github and gitlab one each), at their last fetch or push, then a tab and the commit the host has: ok when one has the local commit, up N when the host is only N local commits behind (not pushed yet), down N when the local branch is N commits behind it, none when the two diverged or the host has no such branch
  host_state() {
    local r ref best="" best_ref="" ahead behind
    for r in $(GIT_OPTIONAL_LOCKS=0 git -C "$dir" remote -v 2>/dev/null | awk -v h="$1" '$2 ~ h { print $1 }' | sort -u); do
      ref=$(GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-parse -q --verify "refs/remotes/$r/$branch" 2>/dev/null) || continue
      [ "$ref" = "$head_sha" ] && { printf 'ok\t%s' "$ref"; return; }
      read -r ahead behind < <(GIT_OPTIONAL_LOCKS=0 git -C "$dir" rev-list --left-right --count "HEAD...$ref" 2>/dev/null)
      # Only pushes missing: keep the remote closest to the local commit
      if [ "${behind:-1}" -eq 0 ]; then
        case $best in
          up*) [ "$ahead" -lt "${best#up }" ] && { best="up $ahead"; best_ref=$ref; } ;;
          *) best="up $ahead"; best_ref=$ref ;;
        esac
      elif [ "${ahead:-1}" -eq 0 ] && [ -z "$best" ]; then
        best="down $behind"; best_ref=$ref
      fi
    done
    printf '%s\t%s' "${best:-none}" "$best_ref"
  }
  # CI of the commit a host has: passed, failed, running, or none when the host ran none; GitHub from the check runs of the commit (gh), GitLab from the last pipeline of the commit (public API); cached per commit, a passed result kept for good, a failed one read again in the background every 10 minutes (a failed job rerun can pass) and a running one after a minute
  ci_state() {
    local host=$1 url=$2 sha=$3 file st age=1
    [ -n "$sha" ] || return
    file="$HOME/.claude/cache/statusline-ci-$host-$sha"
    grep -q '^failed' "$file" 2>/dev/null && age=10
    if [ ! -f "$file" ] || { ! grep -q '^passed' "$file" && [ -n "$(find "$file" -mmin +$age 2>/dev/null)" ]; }; then
      mkdir -p "$HOME/.claude/cache"
      (
        case $host in
          github)
            st=$(gh api "repos/${url#https://github.com/}/commits/$sha/check-runs?per_page=100" --jq 'if (.check_runs | length) == 0 then "none" elif any(.check_runs[]; .status != "completed") then "running" elif any(.check_runs[]; .conclusion == "failure" or .conclusion == "timed_out" or .conclusion == "cancelled" or .conclusion == "action_required" or .conclusion == "startup_failure") then "failed" else "passed" end' 2>/dev/null) ;;
          gitlab)
            local enc; enc=$(printf '%s' "${url#https://gitlab.com/}" | sed 's#/#%2F#g')
            st=$(curl -sf -m 10 "https://gitlab.com/api/v4/projects/$enc/pipelines?sha=$sha&per_page=1" | jq -r '.[0].status // "none"' 2>/dev/null)
            case $st in success) st=passed ;; failed|canceled) st=failed ;; running|pending|created|preparing|waiting_for_resource|scheduled) st=running ;; "") ;; *) st=none ;; esac ;;
        esac
        # Nothing written when the host could not be reached, so the next refresh tries again
        [ -n "$st" ] && printf '%s\n' "$st" > "$file.tmp" && mv "$file.tmp" "$file"
      ) >/dev/null 2>&1 &
    fi
    [ -f "$file" ] && read -r st < "$file"
    printf '%s' "$st"
  }
  # Each host: its icon, the only link, to the repository there, then one mark: up to date, green ✓ when its CI passed (or it ran none), red ✗ when it failed, yellow ⏳ while it runs; behind, the commits left to push (yellow ↑N) or to pull (cyan ↓N) before the mark of the CI of what the host has; diverged or no branch there, red ✗ alone
  host_field() {
    local state sync sha ci mark
    state=$(host_state "$2"); sync=${state%%$'\t'*}; sha=${state#*$'\t'}
    ci=$(ci_state "$1" "$3" "$sha")
    case $ci in
      failed) mark=$(printf '\033[91m✗\033[0m') ;;
      running) mark=$(printf '\033[93m⏳\033[0m') ;;
      *) mark=$(printf '\033[92m✓\033[0m') ;;
    esac
    case $sync in
      ok) ;;
      up*) mark="$(printf '\033[93m↑%s\033[0m' "${sync#up }")$mark" ;;
      down*) mark="$(printf '\033[96m↓%s\033[0m' "${sync#down }")$mark" ;;
      *) mark=$(printf '\033[91m✗\033[0m') ;;
    esac
    printf '%s %s' "$(link "$3" "$4")" "$mark"
  }
  [ -n "$gh_url" ] && hosts=$(host_field github 'github\.com' "$gh_url" "🐱")
  [ -n "$gl_url" ] && hosts="${hosts:+$hosts }$(host_field gitlab 'gitlab\.com' "$gl_url" "🦊")"
  [ -n "$hosts" ] && hosts="[$hosts]"
fi
# Disk size of the repository files, tracked ones and new ones not ignored by .gitignore, in one du call over the list git gives
repo_size=""
if [ -n "$branch" ] && [ -n "$root" ]; then
  bytes=$(cd "$root" && GIT_OPTIONAL_LOCKS=0 git ls-files -co --exclude-standard -z | xargs -0 -r du -cb 2>/dev/null | tail -1 | cut -f1)
  [ -n "$bytes" ] && repo_size=$(awk -v b="$bytes" 'BEGIN { if (b >= 1073741824) printf "%.1fGo", b / 1073741824; else if (b >= 1048576) printf "%.1fMo", b / 1048576; else if (b >= 1024) printf "%.1fKo", b / 1024; else printf "%do", b }')
fi
# Repository, visibility, size, then the host icons grouped between brackets
[ -n "$repo" ] && add "📦 repo: $(white "$repo")$visibility${repo_size:+ ~$repo_size}${hosts:+ $hosts}"
# Branch, unlinked, followed by its sync state with the upstream branch, then in light grey the last commit of the upstream branch, short hash and local date, the one the state is measured against; only the hash is a link, to the diagram of the repository on GitDiagram (gitdiagram.com/<owner>/<name>, from the remote address)
if [ -n "$upstream" ]; then
  IFS=$'\t' read -r u_hash u_time < <(GIT_OPTIONAL_LOCKS=0 git -C "$dir" log -1 --format=$'%h\t%ct' '@{u}' 2>/dev/null)
  [ -n "$u_hash" ] && sync="$sync $(printf '\033[38;2;140;140;140m(%s, %s)\033[0m' "$(link "${repo_url:+https://gitdiagram.com/${repo_url#https://*/}}" "$u_hash")" "$(date -d "@$u_time" '+%d/%m %H:%M')")"
fi
[ -n "$branch" ] && add "🌿 git: $branch${sync:+ $sync}"
# Branches, tags, releases, open pull or merge requests and open issues of the main host only, the one the upstream branch fetches from (a mirror pushed to is never counted): GitHub through one GraphQL call of gh, GitLab through glab (one GraphQL call for the merge requests, issues and releases, and the X-Total header of a one-item REST page for the branches and the tags, which its GraphQL doesn't count); cached and refreshed in the background every 10 minutes so the status line never waits on the network
cnt_host=""; cnt_path=""
case "$repo_url" in
  https://github.com/*/*) command -v gh >/dev/null 2>&1 && { cnt_host=github; cnt_path=${repo_url#https://github.com/}; } ;;
  https://*gitlab*/*/*) command -v glab >/dev/null 2>&1 && { cnt_host=gitlab; cnt_path=${repo_url#https://*/}; } ;;
esac
if [ -n "$cnt_host" ]; then
  cnt_file="$HOME/.claude/cache/statusline-repo-counts-$cnt_host-${cnt_path//\//_}"
  if [ ! -f "$cnt_file" ] || [ -n "$(find "$cnt_file" -mmin +10 2>/dev/null)" ]; then
    mkdir -p "$HOME/.claude/cache"
    # One line of five counts, tab-separated (branches, tags, releases, pull or merge requests, issues), written to a temporary file then moved so a reader never sees half a file
    (
      if [ "$cnt_host" = github ]; then
        c=$(gh api graphql -f owner="${cnt_path%%/*}" -f name="${cnt_path#*/}" -f query='query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { branches: refs(refPrefix: "refs/heads/") { totalCount } tags: refs(refPrefix: "refs/tags/") { totalCount } releases { totalCount } pullRequests(states: OPEN) { totalCount } issues(states: OPEN) { totalCount } } }' --jq '.data.repository | "\(.branches.totalCount)\t\(.tags.totalCount)\t\(.releases.totalCount)\t\(.pullRequests.totalCount)\t\(.issues.totalCount)"' 2>/dev/null)
      else
        gl_host=${repo_url#https://}; gl_host=${gl_host%%/*}
        # X-Total of a one-item page: the count without the list, which GitLab leaves out past 10,000 items
        gl_total() { glab api --hostname "$gl_host" -i "projects/${cnt_path//\//%2F}/repository/$1?per_page=1" 2>/dev/null | tr -d '\r' | sed -n 's/^[Xx]-[Tt]otal: *//p' | head -1; }
        nb=$(gl_total branches); nt=$(gl_total tags)
        rest=$(glab api --hostname "$gl_host" graphql -f fullPath="$cnt_path" -f query='query($fullPath: ID!) { project(fullPath: $fullPath) { releases { count } mergeRequests(state: opened) { count } issues(state: opened) { count } } }' 2>/dev/null | jq -r '.data.project | select(. != null) | "\(.releases.count)\t\(.mergeRequests.count)\t\(.issues.count)"')
        [ -n "$nb" ] && [ -n "$nt" ] && [ -n "$rest" ] && c="$nb	$nt	$rest"
      fi
      [ -n "$c" ] && printf '%s\n' "$c" > "$cnt_file.tmp" && mv -f "$cnt_file.tmp" "$cnt_file"
    ) >/dev/null 2>&1 &
  fi
  if [ -f "$cnt_file" ]; then
    IFS=$'\t' read -r n_branches n_tags n_releases n_prs n_issues < "$cnt_file"
    if [ -n "$n_issues" ]; then
      # Pages of each count on its host (GitLab puts them under /-/), pull requests named merge requests (MR) on GitLab, in yellow when any is open
      if [ "$cnt_host" = github ]; then p=""; pr_page=pulls; pr_name=PR; else p=/-; pr_page=merge_requests; pr_name=MR; fi
      pr_count="$n_prs $pr_name"; [ "$n_prs" -gt 0 ] 2>/dev/null && pr_count=$(printf '\033[93m%s\033[0m' "$pr_count")
      # Open issues coloured like the SonarCloud bugs: green at 0, red otherwise
      issue_count="$n_issues issue$([ "$n_issues" = 1 ] || printf s)"; if [ "$n_issues" = 0 ]; then issue_count=$(printf '\033[92m%s\033[0m' "$issue_count"); else issue_count=$(printf '\033[91m%s\033[0m' "$issue_count"); fi
      add "🌳 $(link "$repo_url$p/branches" "$n_branches branch$([ "$n_branches" = 1 ] || printf es)") · 🏷️  $(link "$repo_url$p/tags" "$n_tags tag$([ "$n_tags" = 1 ] || printf s)") · 🚀 $(link "$repo_url$p/releases" "$n_releases release$([ "$n_releases" = 1 ] || printf s)") · 🔀 $(link "$repo_url$p/$pr_page" "$pr_count") · 🐞 $(link "$repo_url$p/issues" "$issue_count")"
    fi
  fi
fi
# License file at the project root after the branch, linked to the file, under its own name (LICENSE, LICENSE.md or LICENSE.txt), then its type in white between brackets
for f in LICENSE LICENSE.md LICENSE.txt; do
  if [ -n "$proj" ] && [ -f "$proj/$f" ]; then
    # Type from the license field of package.json, else from the title line of the file (MIT License gives MIT, GNU General Public License gives GPL, a version number following it)
    lic_type=$(jq -r '.license // empty | select(type == "string")' "$proj/package.json" 2>/dev/null | tr -d '
')
    if [ -z "$lic_type" ]; then
      lic_head=$(grep -m1 -v '^[[:space:]#]*$' "$proj/$f" | tr -d '
'; grep -m1 -io 'version [0-9.]*' "$proj/$f")
      case "$(printf '%s' "$lic_head" | tr '[:upper:]' '[:lower:]')" in
        *"mit license"*) lic_type=MIT ;;
        *"apache license"*) lic_type="Apache-$(printf '%s' "$lic_head" | grep -io 'version [0-9.]*' | head -1 | awk '{print $2}')" ;;
        *"lesser general public license"*) lic_type="LGPL-$(printf '%s' "$lic_head" | grep -io 'version [0-9.]*' | head -1 | awk '{print $2}')" ;;
        *"affero general public license"*) lic_type="AGPL-$(printf '%s' "$lic_head" | grep -io 'version [0-9.]*' | head -1 | awk '{print $2}')" ;;
        *"general public license"*) lic_type="GPL-$(printf '%s' "$lic_head" | grep -io 'version [0-9.]*' | head -1 | awk '{print $2}')" ;;
        *"mozilla public license"*) lic_type=MPL-2.0 ;;
        *"bsd"*) lic_type=BSD ;;
        *"isc license"*) lic_type=ISC ;;
        *unlicense*|*"this is free and unencumbered"*) lic_type=Unlicense ;;
        *) lic_type="" ;;
      esac
      # No version found leaves a trailing dash, dropped; a whole version number gets its .0 as in SPDX (GPL-3 gives GPL-3.0)
      lic_type=${lic_type%-}
      case $lic_type in *-[0-9]) lic_type="$lic_type.0" ;; esac
    fi
    add "📜 license: $(link "$(file_url "$proj/$f")" "$f")${lic_type:+ $(white "($lic_type)")}"
    break
  fi
done
[ -n "$pr" ] && add "$pr"
newline

# Line 4: Claude Code instruction files and the auto memory under harness:, the project documentation under doc:, the test frameworks under tests:
# CLAUDE.md, AGENTS.md and MEMORY.md separated by a comma, as one harness: field
harness="$claude_md"
[ -n "$agents_md" ] && harness="${harness:+$harness, }$agents_md"
[ -n "$memory_md" ] && harness="${harness:+$harness, }$memory_md"
[ -n "$harness" ] && add "🔧 harness: $harness"
# README.md, SECURITY.md, CHANGELOG.md and CONTRIBUTING.md at the project root, linked, without their size; SECURITY.md and CONTRIBUTING.md dimmed, without the words not used, when the project has none
doc=""
for f in README.md SECURITY.md CHANGELOG.md CONTRIBUTING.md; do
  [ -n "$proj" ] || continue
  if [ -f "$proj/$f" ]; then doc="${doc:+$doc, }$(link "$(file_url "$proj/$f")" "$f")"
  else case $f in SECURITY.md|CONTRIBUTING.md) doc="${doc:+$doc, }$(printf '\033[2m%s\033[0m' "$f")" ;; esac; fi
done
[ -n "$doc" ] && add "📝 doc: $doc"
# Test frameworks of the project after the docs, grouped by type, unit, integration, end-to-end then acceptance: the JavaScript ones from the dependencies of package.json (one jq call), Robot Framework from a .robot file, pytest from its config at the root and behave from its features/environment.py; each name in white, linked to its config file (at the root or in tests/), or to the folder of the first .robot file
# Cached per project, since the file searches take about 2 s under OneDrive: worked out again when the cache is over an hour old or package.json is newer
t_field=""
t_file=""
[ -n "$proj" ] && t_file="$HOME/.claude/cache/statusline-tests-$(printf '%s' "$proj" | sed 's/[^A-Za-z0-9]/-/g')"
if [ -n "$t_file" ] && [ -f "$t_file" ] && [ -z "$(find "$t_file" -mmin +60 2>/dev/null)" ] && ! [ "$proj/package.json" -nt "$t_file" ]; then
  t_field=$(cat "$t_file")
elif [ -n "$proj" ]; then
  t_unit=""; t_int=""; t_e2e=""; t_acc=""
  # Config file of a framework from its base name, at the root first, empty when there is none
  t_cfg() { local f; for f in "$proj"/$1* "$proj"/tests/$1*; do [ -f "$f" ] && { printf '%s' "$f"; return; }; done; }
  # Append a framework, linked to its config, to the list of its type
  t_add() {
    local c item; c=$(t_cfg "$3")
    item=$(link "${c:+$(file_url "$c")}" "$(white "$1")")
    case $2 in
      unit) t_unit="${t_unit:+$t_unit, }$item" ;;
      int) t_int="${t_int:+$t_int, }$item" ;;
      acc) t_acc="${t_acc:+$t_acc, }$item" ;;
      *) t_e2e="${t_e2e:+$t_e2e, }$item" ;;
    esac
  }
  t_deps=""
  [ -f "$proj/package.json" ] && t_deps=" $(jq -r '(.dependencies // {}) + (.devDependencies // {}) | keys | join(" ")' "$proj/package.json" 2>/dev/null | tr -d '\r') "
  case $t_deps in *" jest "*) t_add Jest unit jest.config ;; esac
  case $t_deps in *" vitest "*) t_add Vitest unit vitest.config ;; esac
  case $t_deps in *" mocha "*) t_add Mocha unit .mocharc ;; esac
  case $t_deps in *" jasmine "*) t_add Jasmine unit jasmine.json ;; esac
  case $t_deps in *" ava "*) t_add AVA unit ava.config ;; esac
  { [ -f "$proj/pytest.ini" ] || [ -f "$proj/conftest.py" ]; } && t_add pytest unit pytest.ini
  # Integration libraries, which run under the unit runner: Supertest (HTTP handlers), Testcontainers (real services in containers), MSW (mocked network)
  case $t_deps in *" supertest "*) t_add Supertest int supertest ;; esac
  case $t_deps in *" testcontainers "*) t_add Testcontainers int testcontainers ;; esac
  case $t_deps in *" msw "*) t_add MSW int msw ;; esac
  # Playwright is end-to-end; when its browser specs are named *.browser.spec.*, the other specs of their folder run in Node without a browser (the built site, whole scripts), so Playwright counts as integration too
  case $t_deps in *" @playwright/test "*|*" playwright "*)
    t_pw=$(find "$proj" -maxdepth 3 -path "$proj/node_modules" -prune -o -name '*.browser.spec.*' -print -quit 2>/dev/null)
    [ -n "$t_pw" ] && [ -n "$(find "${t_pw%/*}" -maxdepth 1 -name '*.spec.*' ! -name '*.browser.spec.*' -print -quit 2>/dev/null)" ] && t_add Playwright int playwright.config
    t_add Playwright e2e playwright.config ;;
  esac
  case $t_deps in *" cypress "*) t_add Cypress e2e cypress.config ;; esac
  case $t_deps in *" webdriverio "*|*" @wdio/cli "*) t_add WebdriverIO e2e wdio.conf ;; esac
  # Robot Framework from the first .robot file within three levels, node_modules left out, linked to its folder
  t_robot=$(find "$proj" -maxdepth 3 -path "$proj/node_modules" -prune -o -name '*.robot' -print -quit 2>/dev/null)
  # It drives the site end to end and is built for acceptance tests (keyword-driven, ATDD), so it counts as both, like Playwright as integration and end-to-end
  if [ -n "$t_robot" ]; then
    t_rf=$(link "$(file_url "${t_robot%/*}")" "$(white "Robot Framework")")
    t_e2e="${t_e2e:+$t_e2e, }$t_rf"
    t_acc="${t_acc:+$t_acc, }$t_rf"
  fi
  # Acceptance frameworks written in Gherkin: Cucumber from package.json, behave from its features/environment.py
  case $t_deps in *" @cucumber/cucumber "*) t_add Cucumber acc cucumber ;; esac
  [ -f "$proj/features/environment.py" ] && t_add behave acc features/environment.py
  # Each type in light grey before its frameworks, joined by a middle dot
  [ -n "$t_unit" ] && t_field="$(printf '\033[38;2;140;140;140munit:\033[0m') $t_unit"
  [ -n "$t_int" ] && t_field="${t_field:+$t_field · }$(printf '\033[38;2;140;140;140mintegration:\033[0m') $t_int"
  [ -n "$t_e2e" ] && t_field="${t_field:+$t_field · }$(printf '\033[38;2;140;140;140me2e:\033[0m') $t_e2e"
  [ -n "$t_acc" ] && t_field="${t_field:+$t_field · }$(printf '\033[38;2;140;140;140macceptance:\033[0m') $t_acc"
  mkdir -p "$HOME/.claude/cache"; printf '%s' "$t_field" > "$t_file"
fi
[ -n "$t_field" ] && add "🧪 tests: $t_field"
newline

# Line 5: context, compaction and prompt cache
# Laid out like the compaction and the cache: context: percentage (tokens used) [window size]
if [ -n "$ctx" ]; then
  used=""
  # Tokens used on the same gradient as the percentage
  [ -n "$ctx_size" ] && used=" ($(grad "$(printf '%.0f' "$ctx")" "$(tokens $(awk -v p="$ctx" -v s="$ctx_size" 'BEGIN { printf "%d", p * s / 100 }')) used")) $(printf '\033[38;2;140;140;140m[window:%s]\033[0m' "$(tokens "$ctx_size")")"
  context_field="📊 context: $(pct "$ctx")$used"
  # Auto-compact point, which the status line input does not give, following "Default auto-compact thresholds" in code.claude.com/docs/en/model-config
  if [ -n "$ctx_size" ]; then
    # A window set by CLAUDE_CODE_AUTO_COMPACT_WINDOW, else by modelSettings.<model>.autoCompactWindow or autoCompactWindow in ~/.claude/settings.json, is where compaction happens, capped at the context window
    window=${CLAUDE_CODE_AUTO_COMPACT_WINDOW:-}
    [ -z "$window" ] && window=$(jq -r --arg m "${model_id%%\[*}" '(.modelSettings[$m].autoCompactWindow // .autoCompactWindow // empty) | select(. != "auto")' ~/.claude/settings.json 2>/dev/null)
    if [ -n "$window" ]; then
      [ "$window" -gt "$ctx_size" ] && window=$ctx_size
      compact_at=$window
    # Sonnet 4.6 and Opus 4.6 compact at their context limit, 200K, or 1M with their [1m] variant, since only native 1M models keep a buffer
    elif [[ $model_id == *-4-6* ]]; then
      compact_at=$ctx_size
    # Native 1M models (Fable, Sonnet 5 and later, Haiku 5.5, Opus 4.7 and later) compact at about 967K, keeping the 33K buffer /context shows
    elif [ "$ctx_size" -ge 1000000 ]; then
      compact_at=$(( ctx_size - 33000 ))
    # Any other model, or a native 1M model held at 200K by CLAUDE_CODE_DISABLE_1M_CONTEXT, compacts at its context limit
    else
      compact_at=$ctx_size
    fi
    window=$ctx_size
    used_tokens=$(awk -v p="$ctx" -v s="$ctx_size" 'BEGIN { printf "%d", p * s / 100 }')
    left_tokens=$(( compact_at - used_tokens )); [ "$left_tokens" -lt 0 ] && left_tokens=0
    # Tokens left before compaction, coloured on the gradient by how close the context is to the compaction point
    # Laid out like the cache: label, compaction point in white, then the tokens left
    # The autocompact buffer is the space kept free under the window, 33k of 1M as /context shows; a field of its own after the context
    # State before the tokens left, like the cache: far in green below 70% of the threshold, near in yellow up to 90%, imminent in red beyond
    filled=$(( used_tokens * 100 / compact_at ))
    if [ "$filled" -lt 70 ]; then cstate=$(printf '\033[92m✓ far\033[0m')
    elif [ "$filled" -lt 90 ]; then cstate=$(printf '\033[93m⚠  near\033[0m')
    else cstate=$(printf '\033[91m✗ imminent\033[0m'); fi
    # Laid out like the cache: compact: state (tokens left) [threshold, buffer]
    context_field="$context_field | 🧹 compact: $cstate ($(grad "$filled" "$(tokens "$left_tokens") left")) $(printf '\033[38;2;140;140;140m[threshold:%s, buffer:%s]\033[0m' "$(tokens "$compact_at")" "$(tokens $(( window - compact_at )))")"
  fi
  add "$context_field"
fi
[ -n "$cache" ] && add "$cache"
newline

# Line 6: SonarCloud
# SonarCloud quality gate of the project (sonar-project.properties), read from the alert_status badge linked in README.md, whose read-only badge token works for a private project; cached and refreshed in the background every 5 minutes
sonar=""
sonar_key=""
[ -n "$proj" ] && [ -f "$proj/sonar-project.properties" ] && sonar_key=$(sed -n 's/^sonar.projectKey=//p' "$proj/sonar-project.properties" | tr -d '\r')
# Else the project of the SonarCloud badge in README.md, for a project under automatic analysis, which has no sonar-project.properties
[ -n "$proj" ] && [ -z "$sonar_key" ] && sonar_key=$(grep -o 'https://sonarcloud.io/api/project_badges/measure?[^)" ]*' "$proj/README.md" 2>/dev/null | grep -o 'project=[^&)" ]*' | head -1 | sed 's/^project=//')
# Else the key SonarCloud gives a GitHub repository it imports (owner_repo), only guessed, shown when its check run is found on the upstream commit
sonar_guess=""
[ -n "$proj" ] && [ -z "$sonar_key" ] && [[ $fetch_url == https://github.com/*/* ]] && { sonar_key=${fetch_url#https://github.com/}; sonar_key=${sonar_key/\//_}; sonar_guess=1; }
if [ -n "$sonar_key" ]; then
  sq_file="$HOME/.claude/cache/statusline-sonar-$sonar_key"
  if [ ! -f "$sq_file" ] || [ -n "$(find "$sq_file" -mmin +5 2>/dev/null)" ]; then
    mkdir -p "$HOME/.claude/cache"
    # GitHub repository and commit of the upstream branch, whose SonarCloud check run gives the analysed commit and its date, since the private project's API needs a token
    gh_repo=""; [[ $fetch_url == https://github.com/* ]] && gh_repo=${fetch_url#https://github.com/}
    u_sha=""; [ -n "$upstream" ] && u_sha=$(git -C "$dir" rev-parse '@{u}' 2>/dev/null)
    (
      badge=$(grep -o 'https://sonarcloud.io/api/project_badges/measure?[^)" ]*metric=alert_status[^)" ]*' "$proj/README.md" 2>/dev/null | head -1)
      [ -n "$badge" ] || badge="https://sonarcloud.io/api/project_badges/measure?project=$sonar_key&metric=alert_status"
      # Value shown by the badge of one metric: its SVG holds the metric label and the value, the label being dropped by name
      measure() { curl -sf -m 10 "${badge/metric=alert_status/metric=$1}" | grep -o '<text[^>]*>[^<]*</text>' | sed 's/<[^>]*>//g' | grep -vix -e "$2" -e 'measure has not been found' | head -1; }
      run=""
      [ -n "$gh_repo" ] && [ -n "$u_sha" ] && command -v gh >/dev/null && run=$(gh api "repos/$gh_repo/commits/$u_sha/check-runs" --jq '[.check_runs[] | select(.app.slug == "sonarqubecloud" and .status == "completed")][0] | select(. != null) | "\(.head_sha[0:7])\t\(.completed_at)"' 2>/dev/null)
      st=$(measure alert_status 'quality gate')
      # Visibility of the project: its components API answers without a token only when it is public
      if curl -sf -m 10 "https://sonarcloud.io/api/components/show?component=$sonar_key" >/dev/null; then vis=public; else vis=private; fi
      metrics=""
      case "$st" in
        passed|failed)
          # The other metrics fetched in parallel, each into its own temporary file, read once all are done
          tmp=$(mktemp -d)
          for m in "reliability_rating:reliability" "security_rating:security" "sqale_rating:maintainability" "coverage:coverage" "duplicated_lines_density:duplicated lines" "ncloc:lines of code" "bugs:bugs" "vulnerabilities:vulnerabilities" "code_smells:code smells" "sqale_index:technical debt"; do
            ( measure "${m%%:*}" "${m#*:}" > "$tmp/${m%%:*}" ) &
          done
          wait
          for m in reliability_rating security_rating sqale_rating coverage duplicated_lines_density ncloc bugs vulnerabilities code_smells sqale_index; do metrics="$metrics	$(cat "$tmp/$m" 2>/dev/null)"; done
          rm -rf "$tmp" ;;
        # No status from the badge (Project not found for a private project without its token): private, unless the key is only guessed and no SonarCloud check run backs it, then nothing
        *) if [ -z "$sonar_guess" ] || [ -n "$run" ]; then st=private; else st=""; fi ;;
      esac
      # Status, the analysed short hash and completion time when found, then the ten metrics, separated by | on one line, written to a temporary file then moved so a reader never sees half a file; an empty status still written, so the check waits 5 minutes
      # No finished SonarCloud check run on the pushed commit yet (analysis running): the last analysed commit and time of the cache are kept
      [ -n "$run" ] || { [ -f "$sq_file" ] && IFS='|' read -r _ prev_hash prev_time _ < "$sq_file" && [ -n "$prev_hash" ] && run="$prev_hash	$prev_time"; }
      [ -n "$run" ] || run=$'\t'
      # Ten empty metrics when the badge gave none, so the visibility stays the last field
      [ -n "$metrics" ] || metrics=$'\t\t\t\t\t\t\t\t\t\t'
      # Tabs turned into | since read collapses empty fields between tabs, which are whitespace to it
      printf '%s\t%s%s\t%s\n' "$st" "$run" "$metrics" "$vis" | tr '\t' '|' > "$sq_file.tmp" && mv "$sq_file.tmp" "$sq_file"
    ) >/dev/null 2>&1 &
  fi
  sq=""
  [ -f "$sq_file" ] && IFS='|' read -r sq sq_hash sq_time sq_rel sq_sec sq_main sq_cov sq_dup sq_loc sq_bugs sq_vulns sq_smells sq_debt sq_vis < "$sq_file"
  # A cache written before the technical debt field holds the visibility in its place, until its next refresh
  case "$sq_debt" in public|private) sq_vis=$sq_debt; sq_debt="" ;; esac
  if [ -n "$sq" ]; then
    # Passed in green, failed in red, a private project without its badge token as "?" in grey (the lock after it says private), anything else in grey
    case "$sq" in
      passed) sq=$(printf '\033[92m✓ passed\033[0m') ;;
      failed) sq=$(printf '\033[91m✗ failed\033[0m') ;;
      private) sq=$(printf '\033[38;2;140;140;140m%s\033[0m' "?") ;;
      *) sq=$(printf '\033[38;2;140;140;140m%s\033[0m' "$sq") ;;
    esac
    # Analysed commit and local time in light grey, like Netlify, only the commit linked, to the project summary on SonarCloud, after the visibility of the project (globe when public, closed lock with key when private) and a space
    case "$sq_vis" in public) vis_icon="🌐 " ;; private) vis_icon="🔐 " ;; *) vis_icon="" ;; esac
    if [ -n "$sq_hash" ]; then
      when=$(date -d "$sq_time" '+%d/%m %H:%M' 2>/dev/null)
      sq="$sq $(printf '\033[38;2;140;140;140m(%s%s%s)\033[0m' "$vis_icon" "$(link "https://sonarcloud.io/summary/new_code?id=$sonar_key" "$sq_hash")" "${when:+, $when}")"
    # The visibility alone, between brackets, while the analysis of the pushed commit is not done yet
    elif [ -n "$vis_icon" ]; then
      sq="$sq $(printf '\033[38;2;140;140;140m(%s)\033[0m' "${vis_icon% }")"
    fi
    # Security, reliability and maintainability ratings between brackets, each after its icon (shield, gear, tools) and on the gradient from A in green to E in red
    rating() { case "$1" in A) grad 0 A ;; B) grad 30 B ;; C) grad 55 C ;; D) grad 75 D ;; E) grad 100 E ;; *) printf '%s' "$1" ;; esac; }
    [ -n "$sq_rel$sq_sec$sq_main" ] && sq="$sq [🛡️ $(rating "$sq_sec") ⚙️ $(rating "$sq_rel") 🛠️ $(rating "$sq_main")]"
    # Coverage on the gradient the other way round, red when low, after an umbrella, then duplicated lines after a clipboard, red from 10%, and lines of code uncoloured after a ruler icon, joined by middle dots
    extra=""
    if [ -n "$sq_cov" ]; then c=${sq_cov%\%}; extra="☂️ $(grad $(( 100 - ${c%.*} )) "$sq_cov")"; fi
    if [ -n "$sq_dup" ]; then d=${sq_dup%\%}; extra="${extra:+$extra · }📋 $(grad $(( ${d%.*} * 10 )) "$sq_dup")"; fi
    [ -n "$sq_loc" ] && extra="${extra:+$extra · }📏 $sq_loc"
    [ -n "$extra" ] && sq="$sq $extra"
    # Bugs, vulnerabilities and code smells always shown, the count in green at 0, otherwise red for bugs and vulnerabilities and yellow for code smells
    count() { if [ "$1" = 0 ]; then printf '\033[92m%s\033[0m' "$1"; else printf '\033[%sm%s\033[0m' "$2" "$1"; fi; }
    # Joined to the metrics and to each other by middle dots
    [ -n "$sq_bugs" ] && sq="$sq · 🐛 $(count "$sq_bugs" 91)"
    [ -n "$sq_vulns" ] && sq="$sq · 🔒 $(count "$sq_vulns" 91)"
    [ -n "$sq_smells" ] && sq="$sq · 💩 $(count "$sq_smells" 93)"
    # Technical debt as SonarCloud rounds it (min, h, d) after flying money, green at 0 and yellow otherwise like the code smells it comes from
    [ -n "$sq_debt" ] && sq="$sq · 💸 $(count "$sq_debt" 93)"
    add "🚨 Sonar$(plan sonar): $sq"
  fi
fi
# Snyk after Sonar on its line; for a project that mentions Snyk in its package.json: snyk links to the projects of the nicoboga4075 organisation, then the open issues of its two Snyk projects for this repository added up, [1] and [2] linking to each
if [ -n "$proj" ] && [ -f "$proj/package.json" ] && grep -qi 'snyk' "$proj/package.json"; then
  snyk_org="https://app.snyk.io/org/nicoboga4075"
  snyk_projects="9cc51d76-5f85-46e1-b1fd-4eb6a4541641 c1edb370-c328-4fee-a8af-09b52e247ef5"
  # The counts need a Snyk login: SNYK_TOKEN (an API token), else the OAuth login snyk auth saved in configstore/snyk.json; fetched in the background every 15 minutes into a cache, as "<open issues of project 1> <of project 2>"
  sn_file="$HOME/.claude/cache/statusline-snyk"
  sn_store="$HOME/.config/configstore/snyk.json"
  if { [ -n "$SNYK_TOKEN" ] || [ -f "$sn_store" ]; } && { [ ! -f "$sn_file" ] || [ -n "$(find "$sn_file" -mmin +15 2>/dev/null)" ]; }; then
    mkdir -p "$HOME/.claude/cache"
    (
      v="version=2024-10-15"
      if [ -n "$SNYK_TOKEN" ]; then hdr="Authorization: token $SNYK_TOKEN"
      else
        # The OAuth access token lasts an hour: once expired, any authenticated snyk command refreshes it from the refresh token
        expiry=$(jq -r '.INTERNAL_OAUTH_TOKEN_STORAGE // empty | fromjson | .expiry // empty' "$sn_store" 2>/dev/null)
        if [ -z "$expiry" ] || [ "$(date -d "$expiry" +%s 2>/dev/null || echo 0)" -lt $(( $(date +%s) + 60 )) ]; then snyk whoami --experimental >/dev/null 2>&1; fi
        sn_access=$(jq -r '.INTERNAL_OAUTH_TOKEN_STORAGE // empty | fromjson | .access_token // empty' "$sn_store" 2>/dev/null)
        [ -n "$sn_access" ] || exit 0
        hdr="Authorization: Bearer $sn_access"
      fi
      org_id=$(curl -sf -m 10 -H "$hdr" "https://api.snyk.io/rest/orgs?slug=nicoboga4075&$v" | jq -r '.data[0].id // empty')
      [ -n "$org_id" ] || exit 0
      counts=""
      for pid in $snyk_projects; do
        # Open issues of one project, following the pages of 100; the API keeps an ignored issue open (attributes.ignored), so those are left out, as on the project page
        n=0; next="/rest/orgs/$org_id/issues?$v&scan_item.type=project&scan_item.id=$pid&status=open&limit=100"
        while [ -n "$next" ]; do
          page=$(curl -sf -m 10 -H "$hdr" "https://api.snyk.io$next") || exit 0
          n=$(( n + $(printf '%s' "$page" | jq '[.data[] | select(.attributes.ignored != true)] | length') ))
          next=$(printf '%s' "$page" | jq -r '.links.next // empty')
        done
        counts="${counts:+$counts }$n"
      done
      printf '%s' "$counts" > "$sn_file"
    ) >/dev/null 2>&1 &
  fi
  sn_total=""
  if [ -f "$sn_file" ]; then read -r sn1 sn2 < "$sn_file"; [ -n "$sn1$sn2" ] && sn_total=$(( ${sn1:-0} + ${sn2:-0} )); fi
  # Total in green at 0, yellow above; left out while unknown (no API token yet), so the field reads "Snyk: [1] [2]"
  sn_count=""
  if [ -n "$sn_total" ]; then
    if [ "$sn_total" = 0 ]; then sn_col=92; else sn_col=93; fi
    sn_count="$(printf '\033[%sm%s\033[0m' "$sn_col" "$sn_total") "
  fi
  set -- $snyk_projects
  add "🐺 Snyk$(plan snyk): ${sn_count}[$(link "$snyk_org/project/$1" "1")] [$(link "$snyk_org/project/$2" "2")]"
fi

# GitLab Runner built after Snyk and shown first on the line of the articles, before Feedly, for a project with a .gitlab-ci.yml (at the root or in .gitlab/) on a machine with the gitlab-runner Windows service: its state from sc query at each refresh, its version from the executable of the service, cached as "<path>|<version>" and read again in the background when the executable is newer than the cache (an update), since gitlab-runner --version takes about 300 ms
gr_field=""
if [ -n "$proj" ] && { [ -f "$proj/.gitlab-ci.yml" ] || [ -f "$proj/.gitlab/.gitlab-ci.yml" ]; } && command -v sc.exe >/dev/null 2>&1; then
  gr_state=$(sc.exe query gitlab-runner 2>/dev/null | tr -d '\r' | sed -n 's/^[[:space:]]*STATE[[:space:]]*:[[:space:]]*[0-9]*[[:space:]]*\([A-Z_]*\).*/\1/p')
  if [ -n "$gr_state" ]; then
    gr_file="$HOME/.claude/cache/statusline-gitlab-runner"
    gr_exe=""; gr_v=""
    [ -f "$gr_file" ] && IFS='|' read -r gr_exe gr_v < "$gr_file"
    if [ ! -f "$gr_file" ] || [ -z "$gr_exe" ] || [ "$gr_exe" -nt "$gr_file" ]; then
      mkdir -p "$HOME/.claude/cache"
      (
        # Executable of the service, the first word of its command line, as a /c/... path
        exe=$(sc.exe qc gitlab-runner 2>/dev/null | tr -d '\r' | sed -n 's/^[[:space:]]*BINARY_PATH_NAME[[:space:]]*:[[:space:]]*"\{0,1\}\([^" ]*\).*/\1/p')
        exe=${exe//\\//}; [[ $exe =~ ^([a-zA-Z]):(.*)$ ]] && exe="/${BASH_REMATCH[1],,}${BASH_REMATCH[2]}"
        v=$("$exe" --version 2>/dev/null | tr -d '\r' | sed -n 's/^Version:[[:space:]]*//p')
        [ -n "$v" ] && printf '%s|%s' "$exe" "$v" > "$gr_file"
      ) >/dev/null 2>&1 &
    fi
    case "$gr_state" in
      # Running in green, starting or stopping in yellow, stopped or anything else in red
      RUNNING) gr_st=$(printf '\033[92m✓ running\033[0m') ;;
      *_PENDING) gr_st=$(printf '\033[93m⋯ %s\033[0m' "$(printf '%s' "${gr_state%_PENDING}" | tr '[:upper:]' '[:lower:]')") ;;
      *) gr_st=$(printf '\033[91m✗ %s\033[0m' "$(printf '%s' "$gr_state" | tr '[:upper:]' '[:lower:]')") ;;
    esac
    # GitLab linked to the runners of the project on GitLab (CI/CD settings), from the gitlab.com remote, Runner linked to the folder of the service executable (C:\GitLab-Runner), the version and the state added with the field
    gr_url=$(GIT_OPTIONAL_LOCKS=0 git -C "$proj" remote -v 2>/dev/null | awk '$2 ~ /gitlab\.com/ { print $2; exit }' | sed -E 's#^git@([^:]+):#https://\1/#; s#^ssh://git@#https://#; s#\.git$##')
    gr_field="🏃 $(link "${gr_url:+$gr_url/-/settings/ci_cd#js-runners-settings}" "$(white "GitLab")") $(link "${gr_exe:+$(file_url "${gr_exe%/*}")}" "$(white "Runner")")"
  fi
fi

# npm audit, shown in the npm field of the versions after Snyk, for a project with a package-lock.json: run in the background every 15 minutes, or as soon as the lock file changes, into a cache, as "<critical> <high> <moderate> <low> <total>"
na_field=""
if [ -n "$proj" ] && [ -f "$proj/package-lock.json" ]; then
  na_file="$HOME/.claude/cache/statusline-npm-audit-$(basename "$proj")"
  if [ ! -f "$na_file" ] || [ -n "$(find "$na_file" -mmin +15 2>/dev/null)" ] || [ "$proj/package-lock.json" -nt "$na_file" ]; then
    mkdir -p "$HOME/.claude/cache"
    (
      cd "$proj" || exit 0
      line=$(npm audit --json 2>/dev/null | jq -r '.metadata.vulnerabilities // empty | "\(.critical) \(.high) \(.moderate) \(.low) \(.total)"' | tr -d '\r')
      [ -n "$line" ] && printf '%s' "$line" > "$na_file"
    ) >/dev/null 2>&1 &
  fi
  if [ -f "$na_file" ]; then
    read -r na_crit na_high na_mod na_low na_total < "$na_file"
    if [ -n "$na_total" ]; then
      # Total in green at 0, red with any critical or high one, yellow otherwise, then the count of each severity present between brackets, critical and high in red, moderate in yellow, low in grey
      if [ "$na_total" = 0 ]; then na_col=92; elif [ $(( na_crit + na_high )) -gt 0 ]; then na_col=91; else na_col=93; fi
      na_detail=""
      [ "$na_crit" -gt 0 ] && na_detail="$na_detail $(printf '\033[91m%s critical\033[0m' "$na_crit")"
      [ "$na_high" -gt 0 ] && na_detail="$na_detail $(printf '\033[91m%s high\033[0m' "$na_high")"
      [ "$na_mod" -gt 0 ] && na_detail="$na_detail $(printf '\033[93m%s moderate\033[0m' "$na_mod")"
      [ "$na_low" -gt 0 ] && na_detail="$na_detail $(printf '\033[38;2;140;140;140m%s low\033[0m' "$na_low")"
      na_field="🦠 $(printf '\033[%sm%s\033[0m' "$na_col" "$na_total")${na_detail:+ [${na_detail# }]}"
    fi
  fi
fi

# Latest versions, for the * after a version that has a newer one: npm, TypeScript, Bootstrap and jQuery from the npm registry, Node.js as the newest LTS, fetched in the background once a day into a cache of name=version lines
lv_file="$HOME/.claude/cache/statusline-latest-versions"
if [ ! -f "$lv_file" ] || [ -n "$(find "$lv_file" -mmin +1440 2>/dev/null)" ]; then
  mkdir -p "$HOME/.claude/cache"
  (
    out=""
    for pkg in npm typescript bootstrap jquery; do
      v=$(curl -fsS --max-time 10 "https://registry.npmjs.org/$pkg/latest" 2>/dev/null | jq -r '.version // empty' | tr -d '\r')
      [ -n "$v" ] && out="$out$pkg=$v"$'\n'
    done
    v=$(curl -fsS --max-time 10 https://nodejs.org/dist/index.json 2>/dev/null | jq -r '[.[] | select(.lts != false)][0].version // empty' | tr -d '\r')
    [ -n "$v" ] && out="${out}node=${v#v}"$'\n'
    # GitLab Runner from the releases of its gitlab.com project (gitlab-org/gitlab-runner, ID 250833)
    v=$(curl -fsS --max-time 10 'https://gitlab.com/api/v4/projects/250833/releases?per_page=1' 2>/dev/null | jq -r '.[0].tag_name // empty' | tr -d '\r')
    [ -n "$v" ] && out="${out}gitlab-runner=${v#v}"$'\n'
    [ -n "$out" ] && printf '%s' "$out" > "$lv_file"
  ) >/dev/null 2>&1 &
fi
# Latest version of a name from the cache, empty when unknown
latest() { [ -f "$lv_file" ] && sed -n "s/^$1=//p" "$lv_file" | tr -d '\r' | head -n 1; }
# * of a newer version in yellow, the colour of the commits since the project version (+N)
star() { printf '\033[93m*\033[0m'; }
# * when the second version is newer than the first, compared field by field (sort -V)
newer() { [ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$2" ] && star; }

# Versions after npm audit, each in white like every version but the project one: npm with its audit then Node.js installed, JavaScript as the ECMAScript target of the project's tsconfig.json (read with sed since it may hold comments), TypeScript installed in the project's node_modules
if [ -n "$proj" ] && [ -f "$proj/package.json" ]; then
  # Versions shown as bare numbers in white, without the leading v, which only the project version keeps with its own colour
  node_v=$(node -v 2>/dev/null | tr -d '\r'); node_v=${node_v#v}
  # npm first, its version read from the package.json of the npm bundled next to node, since npm -v takes over a second on Windows
  npm_v=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$(dirname "$(command -v node 2>/dev/null)")/node_modules/npm/package.json" 2>/dev/null | head -n 1)
  # npm audit result after the npm version in the same field, alone under npm: when the version cannot be read
  [ -n "$npm_v$na_field" ] && add "🟥 npm: ${npm_v:+$(white "$npm_v")$(newer "$npm_v" "$(latest npm)")}${npm_v:+${na_field:+ }}$na_field"
  # Node right after npm
  [ -n "$node_v" ] && add "🟩 node: $(white "$node_v")$(newer "$node_v" "$(latest node)")"
  js_v=$(sed -n 's/.*"target"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$proj/tsconfig.json" 2>/dev/null | head -n 1)
  # ECMAScript has a new edition every June: ES<year> from July, ES<year - 1> before, the latest one a target can name
  es_latest=$(( $(date +%Y) - ( $(date +%-m) < 7 ? 1 : 0 ) ))
  js_star=""
  case "$js_v" in [Ee][Ss]20[0-9][0-9]) [ "${js_v#??}" -lt "$es_latest" ] && js_star=$(star) ;; esac
  [ -n "$js_v" ] && add "🟨 js: $(white "$js_v")$js_star"
  ts_v=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$proj/node_modules/typescript/package.json" 2>/dev/null | head -n 1)
  [ -n "$ts_v" ] && add "🟦 ts: $(white "$ts_v")$(newer "$ts_v" "$(latest typescript)")"
  # HTML from the doctype of the layouts (or of the pages at the root), as a number: the bare doctype is 5, an older one gives its own number, such as 4.01, with an X kept for XHTML
  html_dt=$(grep -rhoi -m 1 '<!doctype[^>]*>' "$proj/_includes" "$proj"/*.html 2>/dev/null | head -n 1)
  case "$(printf '%s' "$html_dt" | tr '[:upper:]' '[:lower:]' | tr -s ' ')" in
    "") html_v="" ;;
    "<!doctype html>") html_v=5 ;;
    *) html_v=$(printf '%s' "$html_dt" | grep -oiE 'x?html [0-9.]+' | head -n 1 | sed -E 's/^[Hh][Tt][Mm][Ll] //; s/^([Xx])[Hh][Tt][Mm][Ll] /X/') ;;
  esac
  # HTML5 is the living standard, the latest: an older doctype gets the *
  [ -n "$html_v" ] && add "🟧 html: $(white "$html_v")$([ "$html_v" != 5 ] && star)"
  # CSS has no version number since CSS 2.1, only levels per module, so 3 (CSS3) as soon as the project has a stylesheet outside node_modules and the built site
  [ -n "$(find "$proj" -path "$proj/node_modules" -prune -o -path "$proj/_site" -prune -o -name '*.css' -print -quit 2>/dev/null)" ] && add "🟪 css: $(white 3)"
  # Vendored Bootstrap and jQuery after CSS, their versions read from the licence banner at the top of css/bootstrap.min.css and js/jquery.min.js
  bs_v=$(head -c 300 "$proj/css/bootstrap.min.css" 2>/dev/null | grep -aoE 'Bootstrap v[0-9][0-9.]*' | head -n 1)
  [ -n "$bs_v" ] && add "🅱️ bootstrap: $(white "${bs_v#Bootstrap v}")$(newer "${bs_v#Bootstrap v}" "$(latest bootstrap)")"
  jq_v=$(head -c 300 "$proj/js/jquery.min.js" 2>/dev/null | grep -aoE 'jQuery v[0-9][0-9.]*' | head -n 1)
  [ -n "$jq_v" ] && add "💲 jquery: $(white "${jq_v#jQuery v}")$(newer "${jq_v#jQuery v}" "$(latest jquery)")"
  # Fonts after jQuery, without a colour: the Google Fonts families linked from the layouts (family= of fonts.googleapis.com), then the self-hosted ones, the @font-face of the stylesheets that load a file with url(), leaving out the local() stand-ins
  gf=$(grep -rhoE 'fonts\.googleapis\.com/css2?\?[^"'"'"' >]*' "$proj/_includes" "$proj"/*.html "$proj"/*.css "$proj/css" 2>/dev/null | grep -oE 'family=[^&:;]+' | sed 's/^family=//; s/+/ /g')
  ff=$(find "$proj" "$proj/css" -maxdepth 1 -name '*.css' -print0 2>/dev/null | xargs -0 perl -0777 -ne 'while (/\@font-face\s*\{([^}]*)\}/g) { my $b = $1; print "$1\n" if $b =~ /url\(/ && $b =~ /font-family\s*:\s*["\x27]?([^;"\x27]+)/ }' 2>/dev/null)
  fonts=$(printf '%s\n%s\n' "$gf" "$ff" | tr -d '\r' | awk 'NF && !seen[tolower($0)]++' | paste -sd ',' | sed 's/,/, /g')
  # Then in light grey the offline stand-ins shown when the web font is not available: the local() fonts of the other @font-face, each followed by its family name between brackets without a leading "Fallback " (the system it is meant for)
  offline=$(find "$proj" "$proj/css" -maxdepth 1 -name '*.css' -print0 2>/dev/null | xargs -0 perl -0777 -ne 'while (/\@font-face\s*\{([^}]*)\}/g) { my $b = $1; next if $b =~ /url\(/ or $b !~ /font-family\s*:\s*["\x27]?([^;"\x27]+)/; my $f = $1; $f =~ s/^Fallback\s+//i; my @l = $b =~ /local\(\s*["\x27]?([^"\x27)]+)/g; print join("/", @l), " ($f)\n" if @l }' 2>/dev/null | tr -d '\r' | awk 'NF && !seen[$0]++' | paste -sd ',' | sed 's/,/, /g')
  [ -n "$fonts" ] && add "🔤 fonts: $(printf '%s' "$fonts")${offline:+ $(printf '\033[38;2;140;140;140m(offline: %s)\033[0m' "$offline")}"
fi

newline

# Line 7: blog articles (the entries of the project's _data/articles.json) and projects of the site
if [ -n "$proj" ] && [ -f "$proj/package.json" ]; then
  n_articles=$(jq -r 'length' "$proj/_data/articles.json" 2>/dev/null | tr -d '\r')
  # Latest publication date and its slug, from the dates of _data/articles.json, in light grey
  last_article=""
  [ -f "$proj/_data/articles.json" ] && IFS='|' read -r la_date la_slug < <(jq -r '[.[] | select(.date)] | max_by(.date) // empty | "\(.date)|\(.slug // "")"' "$proj/_data/articles.json" 2>/dev/null | tr -d '\r')
  [ -n "$la_date" ] && last_article=" $(printf '\033[38;2;140;140;140m(last: %s%s)\033[0m' "$(date -d "$la_date" '+%d/%m/%Y' 2>/dev/null || printf '%s' "$la_date")" "${la_slug:+, $la_slug}")"
  # GitLab Runner first on the line, built after Snyk, added here once its version can get the * of a newer release: the version right after the name, then the state, without a colon
  [ -n "$gr_field" ] && add "$gr_field${gr_v:+ $(white "$gr_v")$(newer "$gr_v" "$(latest gitlab-runner)")} $gr_st"
  # Feedly after the GitLab Runner, before the articles, for a project that publishes Atom feeds (feed_<lang>.xml in .eleventy.js): one link per site language to subscribe to that feed in Feedly
  if [ -n "$nl_site" ] && [ -n "$lang_codes" ] && [ -f "$proj/.eleventy.js" ] && grep -q 'feed_' "$proj/.eleventy.js"; then
    feeds=""
    for code in $lang_codes; do
      # Feedly takes the feed address encoded, ":" as %3A and "/" as %2F
      feed="$nl_site/feed_$code.xml"; feed=${feed//:/%3A}; feed=${feed//\//%2F}
      feeds="$feeds [$(link "https://feedly.com/i/subscription/feed%2F$feed" "$code")]"
    done
    add "📡 Feedly$feeds"
  fi
  [ -n "$n_articles" ] && add "💬 articles: $n_articles$last_article"
  # Projects: the cards of _data/projects.json, which have no date but run in chronological order, so the last card is the latest project; its title without HTML tags, in light grey
  if [ -f "$proj/_data/projects.json" ]; then
    IFS='|' read -r n_projects lp_title < <(jq -r '(.cards // []) | "\(length)|\(.[-1].title // "" | gsub("<[^>]*>"; ""))"' "$proj/_data/projects.json" 2>/dev/null | tr -d '\r')
    [ -n "$n_projects" ] && [ "$n_projects" != 0 ] && add "🗂  projects: $n_projects${lp_title:+ $(printf '\033[38;2;140;140;140m(last: %s)\033[0m' "$lp_title")}"
  fi
fi
newline

# Line 8: the author's profiles, for the project whose package.json lists them in config.socials: each social link in its order (LinkedIn, GitHub, CodinGame, Chess.com), the GitLab profile of the gitlab remote after GitHub, the link pages of the QR codes of the blog (config.qrCodes), then the Calendly page of config.calendly
if [ -n "$proj" ] && [ -f "$proj/package.json" ]; then
  socials=$(jq -r '.config.socials[]? | "\(.icon)\t\(.label)\t\(.href)"' "$proj/package.json" 2>/dev/null | tr -d '\r')
  if [ -n "$socials" ]; then
    gl_owner=$(GIT_OPTIONAL_LOCKS=0 git -C "$proj" remote -v 2>/dev/null | sed -n 's#.*https://gitlab\.com/\([^/]*\)/.*#\1#p' | head -n 1)
    while IFS=$'\t' read -r s_icon s_label s_href; do
      # The icon of each network, and the account whose plan follows it
      case $s_icon in
        linkedin) s_emoji="💼"; s_plan=linkedin ;;
        github) s_emoji="🐱"; s_plan=github ;;
        gamepad) s_emoji="🎮"; s_plan="" ;;
        king-outlined) s_emoji="♟️"; s_plan="" ;;
        *) s_emoji="🔗"; s_plan="" ;;
      esac
      add "$s_emoji $(link "$s_href" "$s_label")${s_plan:+$(plan "$s_plan")}"
      # The GitLab profile right after GitHub, with the same icon as the repository host
      [ "$s_icon" = github ] && [ -n "$gl_owner" ] && add "🦊 $(link "https://gitlab.com/$gl_owner" "GitLab")$(plan gitlab)"
    done <<< "$socials"
    # The link pages of the QR codes of the blog (config.qrCodes), each with the plan of its account
    while IFS=$'\t' read -r q_id q_label q_href; do
      case $q_id in beacons) q_emoji="📶" ;; *) q_emoji="🔗" ;; esac
      add "$q_emoji $(link "$q_href" "$q_label")$(plan "$q_id")"
    done < <(jq -r '.config.qrCodes[]? | "\(.id)\t\(.label)\t\(.href)"' "$proj/package.json" 2>/dev/null | tr -d '\r')
    calendly=$(jq -r '.config.calendly // empty' "$proj/package.json" 2>/dev/null | tr -d '\r')
    [ -n "$calendly" ] && add "📅 $(link "$calendly" "Calendly")$(plan calendly)"
  fi
fi
newline

# Compact status line on one line while the flag file exists, toggled by /statusline-toggle: version and plan, model, session duration, context, 5-hour and 7-day limits, branch and sync
if [ -f "$HOME/.claude/cache/statusline-compact" ]; then
  line=""
  [ -n "$version" ] && add "$(printf '\033[38;2;217;119;87m✻\033[0m')  $(white "Claude Code $version")${plan:+ $(printf '\033[38;2;217;119;87m(%s)\033[0m' "$plan")}"
  [ -n "$model" ] && add "🧠 $(printf '\033[38;2;217;119;87m%s\033[0m' "$model")"
  [ -n "$duration" ] && add "⏱  $duration${started:+ $(printf '\033[38;2;140;140;140m(since %s)\033[0m' "$started")}"
  [ -n "$ctx" ] && add "📊 $(pct "$ctx")"
  [ -n "$five" ] && add "📈 5h:$(pct "$five")"
  [ -n "$week" ] && add "📈 7d:$(pct "$week")"
  # Branch linked to the repository home page on the remote it is fetched from (GitHub here), then the site address linked to the site
  [ -n "$branch" ] && add "🌿 $(link "$repo_url" "$branch")${sync_state:+ $sync_state}"
  # Site shown under the application name, the og:title of the home page, else the repository name (Portfolio), else the folder name, in white, still linked to the site address
  site_label=${app_title:-${repo_name#*/}}; site_label=${site_label:-$folder}
  [ -n "$nl_site" ] && add "🌐 $(link "$nl_site" "$(white "$site_label")")$proj_version"
  out=$line
fi

# Wrap to the terminal: Claude Code gives its width in COLUMNS; a line whose fields would pass it goes on with the next field on a new line instead of being cut with an ellipsis. The visible width leaves out the colour and link escapes, counts emojis as two columns and the variation selector as none, with a 2-column margin since terminals do not all agree on emoji widths. Without COLUMNS the fields are only joined.
printf '%s' "$out" | perl -CSD -e '
  my $max = ($ENV{COLUMNS} // 0) - 2;
  sub vis { my $s = shift; $s =~ s/\e\[[0-9;]*m//g; $s =~ s/\e\]8;;.*?\a//g; my $w = 0;
    for my $c (split //, $s) { my $o = ord $c; $w += $o == 0xFE0F ? 0 : ($o >= 0x1F000 || ($o >= 0x2600 && $o <= 0x27BF)) ? 2 : 1 } $w }
  my @out;
  for my $l (split /\n/, do { local $/; <STDIN> }) {
    my ($cur, $w) = ("", 0);
    for my $f (split /\x1f/, $l) {
      my $fw = vis($f);
      if ($cur eq "") { ($cur, $w) = ($f, $fw) }
      elsif ($max > 0 && $w + 3 + $fw > $max) { push @out, $cur; ($cur, $w) = ($f, $fw) }
      else { $cur .= " | $f"; $w += 3 + $fw }
    }
    push @out, $cur if $cur ne "";
  }
  print join "\n", @out;
'
