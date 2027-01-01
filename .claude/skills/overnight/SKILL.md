---
name: overnight
description: Finish a job unattended in the cloud, straight through usage-limit resets, without asking anything. Use when someone types /overnight, says to work overnight, while they sleep or until it is done, when an "Overnight wake-up" message arrives, or when they ask about or want to stop such a run.
argument-hint: "[the job]"
disallowed-tools: AskUserQuestion
---

# Overnight

The person is going to sleep and wants the job finished when they wake up. You carry it through the plan's usage limits yourself: read the usage while you work, stop cleanly just before a limit, and let one wake-up bring this same conversation back right after the reset.

**On someone's own computer, don't do the job there**, because it stops when the computer sleeps. Push what the job needs, then start a cloud session on this repository, in its everyday environment and never a release one, with the message `/overnight <the job>`. If you have no tool for that, tell them to open claude.ai/code or chatgpt.com/codex on any device, choose this repository and that environment, in Claude also Auto mode, and send the message.

## 1. Usage and the wake-up

In Claude, this prints both limits and when they reset. It takes two seconds and uses next to nothing:

```bash
(cd /tmp && timeout 90 claude -p OK --model haiku --tools "" --strict-mcp-config --setting-sources "" --no-session-persistence --output-format stream-json --verbose </dev/null) | jq -r 'select(.type=="rate_limit_event").rate_limit_info.unifiedWindows | to_entries[] | "\(.key) \(.value.utilization*100|round)% used, resets \(.value.resetsAt|todate)"'
```

**Run it first thing, after every item, before anything big such as subagents, and at least every half hour.** Each time:

1. **Keep one wake-up set for 2 minutes after the `five_hour` reset.** If none is set for that reset yet, use `send_later` from the `claude-code-remote` tools with `at` that time and the message `Overnight wake-up. Follow the overnight skill: continue the job.` It never interrupts you: if you are still working, it waits until your turn ends. It also brings you back when a limit cuts you off without warning. Never use `CronCreate`, `ScheduleWakeup` or `/loop`: those die with the machine.
2. **At 90% of `five_hour` or 97% of `seven_day`, stop.** Finish the step you are in, push, write "Paused, continues at <time>" in the pull request and end the turn. When it is the week that is full, set the wake-up for its reset instead.

If it prints nothing, set the wake-up 5 hours from now, which is always past the reset, and carry on.

In Codex you can't read the usage: the cloud machine has no login for it, so don't try. Set one wake-up at the start that repeats every 30 minutes, with the same message: `automations.create` with `thread_mode` `existing_chat`, `timing_mode` `exact_schedule` and `RRULE:FREQ=MINUTELY;INTERVAL=30`. A run sometimes comes late or not at all, and then the next one brings you back. Don't stop before a limit: Codex may finish the turn it is in, so do the whole job in one turn and push often.

## 2. Before they fall asleep

Do these first, so that any problem shows while they are still there.

1. **Read the usage and set the first wake-up**, before anything else. If that fails, say so at once: without it the run ends at the first limit. Then start the job anyway.
2. **Create a branch and a draft pull request** with the job as a checklist: small items, each with how you will know it works. Pushing now also proves that you can.
3. **Tell them in a few lines** what you will do, the pull request link, how much usage is left and when you continue after the next reset (in Codex: about half an hour after it), and that they can close everything. In Claude, add: if the app just asked them to allow the scheduled task, they must switch this session to Auto mode now, because the next one is set while they sleep. Then carry on in the same turn.

## 3. Work

- **Never ask and never wait for an answer.** Choose what is easiest to undo and note the choice under "For the morning" in the pull request. If an item is blocked, write down why and do the next one.
- **Commit and push after every item**, and at least every half hour. Only pushed work is safe. Tick the item in the pull request in the same step.
- Don't end the turn while an item is open, except to pause for a limit.
- Follow the repository's own instructions and test the way they say. Never merge, publish, deploy, spend money or touch other people's branches.

## 4. When something wakes you

The person set this up, so carry on without asking. Read the usage first. Still over the line, for example because a CI notice woke you early: check that the wake-up is set and end the turn. Otherwise read the pull request and the branch's latest commits, because the machine may be new and the conversation shortened, and continue with the first open item. If three wake-ups in a row bring nothing new, do step 5 with what you have. If the job is already finished, just end the turn.

## 5. When it is finished

Finished means every item is done or blocked for a written reason, or the end time they gave has passed.

1. Read the whole diff once as a critic, fix what you find, and run the repository's full check.
2. Make the pull request the morning report: what changed, how to try it, what the tests said, and "For the morning" with your choices and whatever only they can do. Leave it a draft.
3. **Remove the wake-up that is still set**: `delete_trigger` in Claude, `automations.update` with `is_enabled` false in Codex. This is the very last step, since the app may ask the person to allow it. Do the same whenever they tell you to stop.
