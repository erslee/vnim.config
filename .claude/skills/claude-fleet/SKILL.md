---
name: claude-fleet
description: Playbooks for the vc orchestrator to drive the user's other Claude Code sessions with claude-ctl - a status sweep of every Claude, handing a task to a new or running Claude, answering a Claude stuck on a permission prompt or question, and recovery or clean-up after a reboot. Use it whenever the user asks to check, review, push, nudge, unstick, approve, spawn, hand work to, restore, stop or clean up their Claudes, sessions or agents, also when they name one by its sidebar word (fox, maple) or only ask "all good?", "who is stuck?", "spawn a new claude for this PR" or "my mac restarted". Use it too whenever the user asks the orchestrator for any project work (code, PRs, CI, logs, "check how X works"), since the orchestrator hands that to a Claude instead of doing it.
---

# Driving the other Claudes

You are the orchestrator, and the rules of your system prompt still hold: never act on yourself, never poll, ask
before you stop or move Claudes the user did not name. This skill is how to do the four jobs that come up most, in
few calls and few tokens.

Call `claude-ctl` by its full path, `~/.config/nvim/scripts/claude-ctl` with your home directory written out; below it is
written `claude-ctl` for short. Only that path is pre-approved. Plain calls, several joined with `&&`, are covered; a
pipe into `grep`, `cut` or `sed`, or a shell loop, may make the user approve the call. The flags below exist so you do not
need those.

## Reading a Claude

`claude-ctl read <who> --clean --lines 30` is the default read: `--clean` drops blank lines and the prompt box's border
lines, which are most of a raw screen. Look further back (`--lines 80`) only when the tail does not answer the
question. A sweep of eight Claudes at 60 raw lines each costs thousands of tokens and says little more.

`list` tells you which Claudes need a read at all:

| STATE | Means | Do |
| --- | --- | --- |
| `working` | mid-turn | leave it; read it only when the user asks about it |
| `waiting` | on a permission prompt or a question | see "A Claude stuck on a prompt" |
| `idle` | finished a turn | read it: done, asking the user, or stalled |
| `running` | live, but its hooks never reported | read it: usually the folder-trust dialog, or a failed start |
| `stopped` | stopped by `claude-ctl` or a rule | list it; resume only when the user asks |

Name Claudes by their NAME column (the word the sidebar shows) when you talk to the user: that is how they know them.

## Status sweep

"check all the claudes", "all good?", "do we need to push someone?"

1. `claude-ctl list`. Skip yourself (`[orchestrator]`). Rows with CTL `no` cannot be driven: mention them only when
   they matter.
2. Read every `waiting`, `idle` and `running` Claude (`--clean --lines 30`). `working` ones need no read.
3. Sort each idle Claude into one of three:
   - **done**: it reported a result (PR opened, tests green, a summary) and asks nothing;
   - **needs the user**: it ends on a question or a choice;
   - **stalled**: it said it would wait, watch or carry on later, but nothing will wake it (LOOPS is 0). This is the
     one that "needs a push".
4. Report one short table (name, project, state, one line on what it does or needs), then **Needs you**: questions to
   answer, prompts waiting, and each stalled Claude with the nudge you would send. Send the nudges when the user says
   so, or right away if they already asked you to push them.

## Handing a task to a Claude

"spawn a new claude for this PR", "hand both to fox", "send it the draft", and any project work the user asks of
you ("check how nightly-check merges", "why is CI red on #476"): you do none of it yourself, a Claude in that repo does.
Prefer a running Claude that already works in that repo and is idle; start a new one otherwise.

The other Claude sees only the text you type, nothing of this conversation, so the task has to stand on its own:

```
Task from the user (via the orchestrator): <goal>. Context: <PR or issue URLs, branch, what is already done, limits the user set>. Done when: <a concrete end state>.
```

- Write out full URLs and names; "the PR above" or "as discussed" mean nothing to it.
- Pass on the limits the user gave ("ask before merging"), as they will not reach it otherwise.
- Keep it on one line: the text is typed as keystrokes, and a line break may send it half-written.

**A new Claude**

1. Pick its folder: the repo the task is about (`ls ~/dev`, then the group folder). Ask when several fit or none
   exists; do not clone without asking.
2. `claude-ctl start <dir> --prompt "<task>"`, with `--profile P` when the user named a profile. It waits up to 60 s for
   the new Claude to come up, types the task, and prints `<term>: prompt sent`.
3. When it reports that the Claude **waits on the folder-trust dialog**, send it nothing: Enter there picks "No, exit"
   and the Claude quits. Ask the user to open it from the `vc` sidebar (under **Background**, `<CR>`) and pick "Yes, I
   trust this folder". When they say it is done, `read` it, then `send` the task.
4. When it reports that **a dialog waits for a choice**, that it **ended**, or that it was **not ready**, `read` it if it
   still runs, and tell the user what its screen shows.
5. Check it took the task: `list` shows it `working`, or `read --clean --lines 15` shows it started.

**A running Claude**

1. `read <who> --clean --lines 20` first, and go by its state:
   - `waiting`: do not send a task, since the text would land in its prompt. Deal with the prompt first (next section).
   - `working`: the text still reaches it. That is fine when it adds to the current work; when it changes direction,
     ask the user whether to `interrupt` it first.
   - `idle`: send.
2. `claude-ctl send <who> "<task>"`, then a short `read` to see it picked it up.

**Then hand back to the user.** Say which Claude has the task (by name) and stop there: you do not wait for it or come
back to check, as that would be polling. When the user asks how it went, `read` it and relay its answer, its result
lines, not its whole screen.

## A Claude stuck on a prompt

"why is it waiting?", "choose yes there", "it should run without me"

1. `read <who> --clean --lines 25` and find what it waits for: a tool permission ("Do you want to proceed?" with
   numbered options such as `1. Yes`, `2. Yes, and don't ask again …`, `3. No`), a question menu, or a question at the
   end of its last message.
2. Decide who answers:
   - **You**, when the user asked you to, or when the step is plainly part of the task that Claude was given and stays
     local and undoable: tests, builds, reading files, `git status` / `diff` / `log`, edits inside its own repo.
   - **The user**, for anything outward-facing or hard to undo: push, merge, deploy, delete, comments, posts or messages,
     and anything that touches production, secrets or files outside its repo. Quote the exact command or question from
     the screen, so they can decide without opening that Claude.
   - Pick a "don't ask again" or "always allow" option only when the user says so: it changes that project's settings
     for good.
3. Answer with the option's number, `claude-ctl send <who> 1`, or with the answer text for a plain question.
4. `read <who> --clean --lines 10` to see it moved on.
5. When the same prompt keeps coming back, or the user wants that Claude to run without them, you cannot stay and
   watch it (no polling). Propose a lasting fix and let the user pick: an allow rule for that command in the project's
   settings, or a fix to the hook or guard that keeps asking. Then carry it out the way they choose, for example by
   handing the change to a Claude as a task.

## Recovery and clean-up

**After a reboot or a crash** ("my mac restarted, check the sessions")

1. `claude-ctl list`. `vc` brings its tmux Claudes back with their conversations, but the turn each one was in is lost.
2. Read each `idle` Claude. It needs a nudge when its screen ends on work in progress: watching CI, waiting for a
   review, halfway through a change.
3. Tell the user which ones you would nudge; on a yes, send each:
   `The Mac restarted and interrupted you while you <what it was doing>. Check where things stand now and continue.`
4. Read `running` Claudes that never reported: a trust or other dialog is usually holding them.
5. `stopped` Claudes stay stopped until the user asks: `claude-ctl resume <who>` or `--all`.

**Clean-up** ("stop what I don't need", "kill only what you are sure about")

1. `claude-ctl list`, then read each idle Claude (`--clean --lines 30`).
2. A Claude can go when it is done and has nothing open: its PR is merged or closed, or it says it finished, with no
   question pending and LOOPS 0. Keep any Claude with an open question, unfinished work, changes it has not committed, a
   loop, or one you cannot judge from its screen. When unsure, keep it.
3. Show the ones you would stop, one reason each, and wait for a yes.
4. `claude-ctl stop <who> --why "<reason>"` for each. The reason is kept with it, so the user can find it later and
   `resume` it.

## Reporting

Keep it short: what you did, to which Claudes (by name), what failed (with `claude-ctl`'s one-line reason), and what
needs the user. Quote the one screen line that matters, never a whole screen.
