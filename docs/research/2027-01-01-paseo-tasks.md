# How Paseo defines recurring tasks

Research date: 2027-01-01, Paseo 0.23.2 (nixpkgs' package). Sources: https://paseo.sh/docs/schedules.md, https://paseo.sh/docs/hub/concepts.md, `paseo schedule create --help`, and the source, with paths below. Question: what can the tasks in `paseo-setup.md` (part 2) be made of?

## Schedules

- A schedule is a prompt, a cron expression with a time zone (UTC by default) and a target: provider, model, mode, directory (`packages/protocol/src/schedule/types.ts`). The daemon keeps each as `~/.paseo/schedules/<id>.json`, with its runs, output and errors.
- They are created with `paseo schedule create`, in the app, or by an agent through Paseo's MCP tools. There is no file to declare them in, neither in the module nor in `config.json`.
- Each run is a new agent session. Its workspace is archived at the end, unless `--no-archive-on-finish`; the output stays in `paseo schedule logs <id>`.
- A run that is still going blocks the next one of the same schedule (`runningScheduleIds`). Two schedules on one repo do not block each other.
- **Runs missed while the daemon is down are skipped**, not made up, and a run cut off by a restart is marked failed (`packages/server/src/server/schedule/service.ts`, `recoverInterruptedSchedule`, `nextRunAfterSlot`).
- There is no condition (quota, news) and no retry.
- A worktree per run (`isolation: worktree`) can be set in the app, not with the CLI.

## The others

- **Heartbeat:** a cron prompt into one existing session. Fits `inbox`, if that should also wake by itself.
- **Hub triggers:** YAML files in a repo (`.paseo/triggers/*.yml`) for GitHub, Slack, webhooks and times. The only declarative form, but it needs Paseo's hosted Hub or one of our own: a second service that starts agents.
- **Plugin:** server code with its own timers, with owner permissions on the daemon. Could check quota before a run; more code than a timer and a script.

## Quota

`paseo usage --json` gives per provider a `status` (`available`, `unavailable`, `error`) and `windows` with `usedPct`, `resetsAt` and `durationSeconds` (`packages/protocol/src/messages.ts`, `ProviderUsageWindowSchema`). `usedPct` may be missing or null, which the script must treat as unknown. Not run with a real login.

## Modes without permission prompts

Claude Code: `bypassPermissions`. Codex: `full-access` (`packages/protocol/src/provider-manifest.ts`).

## Fit for the setup file

- Plain tasks: one schedule each, with the prompt "Read tasks/<task>.md and do it". The text lives in git, the time in Paseo.
- Spare-quota tasks and `watch`: the systemd timer and script the setup file describes. A timer with `Persistent=true` also makes up a missed run.
- `reflect` should compare `paseo schedule ls` with the expected times: a skipped run leaves no failure behind.
