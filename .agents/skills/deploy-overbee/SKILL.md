---
name: deploy-overbee
description: Deploy overbee to production (nax) from a chat, and carry on once it's up again. Use whenever overbee is being deployed, including the deploy step of full-send, half-send, quick-send, worktree-send or any other skill, instead of running bin/deploy yourself.
---

# Deploy overbee from a chat

Deploying restarts production overbee, and your reply runs inside it. If you run `bin/deploy` and wait for it, the restart cuts your reply off part way, and you never see how the deploy ended.

`bin/deploy_from_chat` gets around that. It starts `bin/deploy` in the background, detached from your chat's Ruby process, with its output going to `tmp/deploys/<time>.log`. When the deploy has finished, and overbee is up again, it sends this chat a message saying how it went. That message starts your next turn.

## Steps

1. Get everything ready first. `bin/deploy` pushes `main` to origin and deploys what's on origin/main, so the work must already be merged into local `main`. Tests and linters should pass.
2. Run it from the checkout on `main`, in an `execute_ruby` script:

   ```ruby
   system("bin/deploy_from_chat")
   ```

   It prints where its log is, then returns at once.
3. **End your turn straight away.** Say briefly that the deploy is running, and that you'll carry on when its message arrives. Don't wait, sleep, poll the log, or check whether production is up. Any reply still going when overbee restarts gets cut off.
4. The next message, marked `[Sent by bin/deploy_from_chat, not typed by me.]`, gives the outcome and the log's last lines. Carry on from there:
   - **It succeeded:** validate the change in production, then finish the rest of the task and give your final feedback.
   - **It failed:** read the whole log (its path is in the message), fix what's wrong, and deploy again the same way. If it failed before overbee restarted, production is still running the old code.

## If something goes wrong

- **The script says `OVERBEE_CHAT_ID` and `OVERBEE_INSTANCE` aren't set.** Your chat's Ruby process started before overbee set them. End it with a script that runs `exit!`, so the next script starts a fresh process, then run `bin/deploy_from_chat` again.
- **No message arrives.** Look at the log's last lines. It records whether the chat was woken, and why not if it wasn't.
- **A message from overbee says it restarted while you were replying** (`[Sent by overbee, not typed by me.]`). Something restarted overbee during your reply: probably a deploy you ran with plain `bin/deploy`, or one somebody else ran. Check how things stand before doing anything again. In particular, check whether the deploy happened (look at `git log origin/main`, and at what's running on nax) rather than simply deploying again. overbee carries a chat on like this only once in 20 minutes.
- **`bin/deploy` says a deploy is already running.** Wait for that deploy's message rather than starting another.
