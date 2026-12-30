---
name: overnight
description: Finish a job unattended in the cloud, straight through usage-limit resets, without asking anything. Use when someone types /overnight, says to work overnight, while they sleep or until it is done, when an "Overnight wake-up" message arrives, or when they ask about or want to stop such a run.
argument-hint: "[the job]"
disallowed-tools: AskUserQuestion
---

# Overnight

The person is going to sleep and wants the job finished when they wake up. The plan's usage limit may cut you off at any moment. That is fine: an hourly wake-up brings this same conversation back after the reset. So don't watch usage, ration it or slow down. Just keep everything pushed.

**On someone's own computer, don't do the job there**, because it stops when the computer sleeps. Push what the job needs, then start a cloud session on this repository, in its everyday environment and never a release one, with the message `/overnight <the job>`. If you have no tool for that, tell them to open claude.ai/code or chatgpt.com/codex on any device, choose this repository and that environment, and send the message.

## 1. Before they fall asleep

Do these first, so that any problem shows while they are still there.

1. **Set the hourly wake-up into this same conversation, before anything else and in a step of its own.** The app may ask the person to allow it, and they are only there now. Message: `Overnight wake-up. Follow the overnight skill: continue the job, or if it is finished, remove this wake-up.`
   - Claude: `create_trigger` from the `claude-code-remote` tools (find it with tool search), `cron_expression` `0 * * * *`, no session option, since this conversation is the default. Never `CronCreate`, `ScheduleWakeup` or `/loop`: those die with the machine.
   - Codex: `automations.create` with `thread_mode` `existing_chat`, `timing_mode` `exact_schedule` and `RRULE:FREQ=HOURLY`.
   - If that fails, say so at once: without it the run ends at the first usage limit. Then start the job anyway.
2. **Create a branch and a draft pull request** with the job as a checklist: small items, each with how you will know it works. Pushing now also proves that you can.
3. **Tell them in two or three lines** what you will do, the pull request link, that the wake-up is set, and that they can close everything. Then carry on in the same turn.

## 2. Work

- **Never ask and never wait for an answer.** Choose what is easiest to undo and note the choice under "For the morning" in the pull request. If an item is blocked, write down why and do the next one.
- **Commit and push after every item**, and at least every half hour. Only pushed work is safe. Tick the item in the pull request in the same step.
- Don't end the turn while an item is open.
- Follow the repository's own instructions and test the way they say. Never merge, publish, deploy, spend money or touch other people's branches.

## 3. At a wake-up

The person set this up, so carry on without asking. Read the pull request and the branch's latest commits, because the machine may be new and the conversation shortened. Continue with the first open item. If three wake-ups in a row bring nothing new, do step 4 with what you have.

## 4. When it is finished

Finished means every item is done or blocked for a written reason, or the end time they gave has passed.

1. Read the whole diff once as a critic, fix what you find, and run the repository's full check.
2. Make the pull request the morning report: what changed, how to try it, what the tests said, and "For the morning" with your choices and whatever only they can do. Leave it a draft.
3. **Remove the wake-up**: `delete_trigger` in Claude, `automations.update` with `is_enabled` false in Codex. This is the very last step, since the app may ask the person to allow it. Do the same whenever they tell you to stop.
