# E.T. Field Guide

Oct 15, 2026 · [living version](https://claude.ai/code/artifact/c37eb59e-e071-412f-9695-b5aa07ba5200)

E.T. puts the sessions of every machine you own on iPhone and iPad: each session fills the screen, an agent as a page to read or as its terminal, and nearly everything is one tap, one swipe, or one word away. It connects through etd (pair once with `etd invite`); there is no SSH and no tmux.

## Where things are

- **Home:** every agent on every machine, the one that needs you first; then who works, who finished, and what you have seen. Shells and old agents are in one closed row. The ▤ button shows the same by machine.
- **An agent asks you something:** its question is at the top of Home. Tap **Yes**, **Reply** or the mic to answer without opening it; swipe the card left for **Not now**. In another session, a bar under the header shows who is next.
- **Header:** ‹ back to Home, the session's title (tap it to go to any other), page or terminal, the speaker, and ⋯.
- **An agent opens as a page:** its last answer, with headings, tables, and code with a **Copy** button; it goes on while the agent writes. Write or dictate in the **Message** field. For the terminal, tap the button next to the speaker; E.T. remembers that for this session. Claude Code, Codex, Gemini CLI, Grok Build and Antigravity CLI all open as a page; the four others need etd 0.0.46 or newer.
- **When the terminal opens instead:** the agent waits at a menu or a permission prompt, it is a shell, or you set it to **Do not record** in the Logbook (without a transcript there is no page). A new agent starts in the terminal too; its page comes with the first prompt.
- **Seen on all devices (etd 0.0.52 or newer on the Board's machine):** an agent you opened on one device moves to what you have seen on the others too, at their next refresh. A question or permission prompt stays on top everywhere until it is answered.
- **Since you left:** back on a device, Home's first row says *Since you left: 5 new in 2 projects* (on the Mac: **Since You Left** under Board and Logbook). By project, it lists the questions that wait first, then failed checks, decisions (an answer, an Accept, a drop) and delivered work since you last read that project, each one tap from its task, its changes or its session. **Mark Read** (or **Mark All Read**) moves that project's place to its newest news, on every device; a question stays until it is answered. **Read Aloud** says it in a minute, for the way to work. A refresh that fails keeps the list and every place, and says so. Failed checks are those of the 8 newest deliveries shown, asked from the agent's machine. The place is kept for all devices by an etd after 0.0.53 on the Board's machine; with an older one it stays on each device.
- **What it asks, and errors (etd 0.0.52 or newer, after `etd hook install` on the agent's machine):** the card of an agent that waits says what it wants: the command or file (Claude Code, Codex), or Claude Code's question with its choices. **Open** goes to its terminal, where you answer. A turn of Claude Code or Grok Build that an error ended, such as a usage limit, is on top too, with the reason, until you open it or it goes on. Secrets are taken out by their form. The Home Screen widget says only that it waits, and a session on **Do not record** says no more than before.
- **Pi, live (etd 0.0.52 or newer, with etd's Pi extension):** the page shows the reply as it is written, the tools at work, what waits in Pi's queue and how full its context is. Your words go to Pi through etd, never as keys, so they cannot pick an item of a menu in its terminal. While Pi is idle, **Send** starts a run. While it works, **Steer** reaches it before its next model call, after the tools that run now, and **Queue next** after the current work; **Return** steers, as in Pi. **Stop** (or **Esc**) ends the run, and what waited in Pi's queue goes back into the editor of its terminal, unsent. A question from Pi (`ask_owner`) or one of its extensions comes as a card on Home and on the page, with who asks and its choices; the first answer from any device or the terminal wins, and the others see it close. Each message says how it stands: sent, queued, not sent (and why), done, or *Nobody can say if it arrived* — then look at the page; **Send it once more** sends it again only when you tap it. A dialog of another extension needs the terminal: **Open the terminal**. Claude Code, Codex and the other agents keep the terminal path as before.
- **Managed Pi (etd 0.0.52 or newer, turned on with `etd agents managed on` on that machine):** a Pi that etd runs **without a terminal**, only where you choose it. Its row says **Managed**, and its page is all there is: no terminal, no key row, no view-only, no move or rename on the machine. Everything else of a live Pi works on its page. More in **Managed Pi** below.
- **⋯ menu:** New session · Board, Logbook, Files, Browser · Settings · the build.
- **An agent's localhost link:** tap "http://localhost:5173" in a page or a terminal, and E.T. asks once: "Open port 5173 of mac-mini on this iPhone?". **Open** shows it in the Browser through that session's machine, live reload too; **Pages** lists what is open, with **Close**. It is for this iPhone, that port and that session, and ends with the session or after an hour. On the Mac it opens in your browser. A terminal opens only http and https links. It needs etd 0.0.53 or newer on that machine.
- **Logbook → Archive:** search by words of the headline, what was asked and said, the title, the machine, folder, repo, branch, session or agent. Below those sessions, **In what was said** lists the turns whose prompt or reply has every word (or a word that starts with it), the newest first, with the words in bold; a tap opens the transcript at that turn, **Show More** the next page. It needs etd 0.0.53 or newer on the Logbook's archive; an older one says so there, and the search above still works. A transcript's **Export** saves the turns shown (this branch, as far as loaded) as Markdown or JSON Lines; a file without the earlier turns says so at its top. A friction mark of a turn not loaded yet loads earlier parts until it is there. Transcripts that etd's retention removed leave the cards within minutes.
- **Second opinion:** in a Logbook transcript, long-press a turn (on the Mac: right-click) → **Second Opinion…**. Pick the turns to share (the question, and those before it as context), whether the first agent's answer goes too (off: the second answers on its own), and another installed agent on a machine that answers; one that sleeps says so and starts nothing. The text below is exactly what is shared, and you can change it. **Open** starts a fresh session in the same project there and puts the text in the agent's input box, without Return: read it and send it there. **Cancel** changes nothing, and the first conversation is only read. The turn then says *Second opinion: Gemini on gmktec · Compare*: on an iPhone a switch between the two answers, on an iPad and the Mac side by side. The link stays on this device, also after both sessions end.
- **Board:** what waits on you, every agent (model and context), the repositories, each login's 5-hour and weekly use, the tasks, messages. **Board → Resets, machines, what works** has every limit and when it resets.
- **Tokens:** **Board → Resets, machines, what works** also says what filled the windows: tokens for 24 hours, 7, 30 or 90 days, by project, model, agent or machine, each with what came from the cache apart ("4.1M in, 3.9M of it cached · 52k out"). A task's page says the same for its sessions (`task-N`). Tokens only, no prices. Grok Build and Antigravity CLI write none: **not reported**. Sessions on Do not record and subagents' own files are not in the sum. It needs etd 0.0.53 or newer on the Logbook's archive.
- **Confirm a change:** an owner-only change asked from a shell waits for **Confirm** or **Deny** (Home, and **Board → To confirm**). When it carries a long message, note or reason, the whole text shows above the buttons, plain, with **Show all** when it is long: read it before Confirm. A task, message or note that a shell left without Confirm says "a shell on mac-mini, not confirmed" in place of "you": an agent can do that too.
- **Work to review:** a delivery on a task branch says **Changes** on its card (and on the task page, with "3 files · +40 −2 · 2 passed · 1 unknown"). The changes page has the base and the delivered commit, **Since my review | All changes** (Since my review once you revised it), the checks etd recorded on that exact commit apart from **The agent says**, the commits, and each file's hunks. A check with no result for that commit is **unknown**. **Pictures** the agent made (`etd task deliver N --shot "after.png: iPhone 17 Pro, dark"`) are under The agent says, each with its device and the commit it was made on, in orange when that is not the delivered one; tap one for full screen and swipe between them; on an iPad and the Mac a before stands beside its after (etd 0.0.53 or newer on the Board's machine and the agent's). Tap a hunk's header or one line: its path, line numbers and text go into the **Revise** field at the bottom; write what to change and tap Revise. When the branch moved after the delivery, the page says so, and Accept asks first. Accept merges only the commit you saw.
- **An agent's question:** an agent can ask you with answers to tap (`etd task add "…" --for you --choice …`). Home, the Board's **For you** and the task page show them as buttons, the one it recommends first. A tap answers, closes the task, and sends your answer to the agent as a message, as **Reply** does; **Reply** is for other words. A second device then finds it answered. Nothing is ever answered for you. Several questions at once (`--question` and its `--choice`s for each) come on one card, a row of choices for each: a tap picks one, and **Send** answers them all in one message once each has one. It needs an etd after 0.0.52 on the Board's machine; an older one shows the choices as lines of the text.
- **Later:** swipe right on a task for you, or tap **Later** on its page: Tonight, Tomorrow, Next week or a date. It leaves the lists and counts until then; one closed row at the end of **For you** says "3 later", with each task's day in your time zone and **Now** to open it at once. On that day it is open again at the top of For you, with one push. In a shell: `etd task block N --until 2027-02-01 -m "…"`. It needs etd 0.0.53 or newer on the Board's machine.
- **What a delivery says and what etd finds (an etd after 0.0.52 on the Board's machine and the agent's):** the changes page starts with the agent's own fields under **The agent says**: what to look at, the commit and what it depends on, compatibility, what it did not check, risks, and checks it says ran elsewhere (the whole text is below them). Then the checks the change needs, by its files (the project's `.etd/checks.json`), each as etd finds it on exactly this commit: passed or failed, did not run, the checkout changed, another command, only on an earlier commit, or missing, with the agent's word beside it, never in its place. **What there is evidence for** has implemented, verified, accepted, merged and released, each on its own: a release tag is not a build that a device runs, and a done is no Accept. Focused runs and diagnostics are apart under **Other runs**, five until **Show all**. A done task whose delivery names a commit has the page too, without Accept. An older etd's page is as before.
- **Child agents:** an agent can give parts of its work to other agents on any machine, as many as it wants, and those can do the same. A child stands below its parent on the Board, and its answer goes to the parent. You get it only when the parent ends first: until then its page has no Accept or Revise, and a swipe does not mark it done.
- **Find a task:** pull the Board down for the search field: `#12`, words of the title or text, a project, who it is for, its state. **Show closed tasks** at the bottom (or **Search closed tasks too**) adds the done and dropped ones.
- **A task's page:** **Depends on** lists the tasks it comes after, each open or done (a row says "after #3" while one is open). An Autopilot task has its **Budget**: tool calls and time, each of its limit, and the model it started with; a child agent's has no limit.
- **A change on its way:** while Start, Give to, Send, Done, Accept or another change waits for the Board (a start takes about 5 seconds), a bar at the bottom says what runs, with a spinner and the seconds, and the task page's buttons wait until it is done.
- **Autopilot → Model:** the model its agents start with: each machine's default, Fable, Opus, Sonnet, Haiku, or **Other…** for a model's full name. A task keeps the model it started with.
- **Autopilot → Machines:** each machine's 5-hour and weekly use as a bar, with the limit marked where Autopilot starts nothing more there (80 % and 70 % until you change them), when each resets, what runs and why it waits. **Edit** sets that machine's agents at a time and its two limits; **Edit All** sets them on every machine. The model and the limits need an etd after 0.0.52 on the Board's machine; with an older one the page shows 80 % and 70 % and no Edit.
- **Autopilot → Allow Projects…:** tick the projects the Board knows (**All** at the top), or type others by name, how many tasks a day each, until when, and on which machines (none picked: any); **Every other project** covers the ones with no approval of their own. Projects with an approval are listed apart. **Select** on the approvals picks several to revoke at once. Autopilot starts only tasks for anyone: one for you or for an agent stays where it is, also with its switch on.
- **New task:** besides title, text and who it is for: its project, the abilities it needs (`xcode`), and with Autopilot its switch and Priority.
- **Start on a machine that is off:** the task waits, and its agent starts when that machine is back. The task page says so ("starts when Erics-MacBook-Air is back"), with **Cancel**; **Start** there chooses another machine. After 24 hours the task is open again, and you get one push.
- **Board → Repositories:** every repository that two or more of your machines have. etd keeps the clean checkouts level with origin by itself. A row is a checkout that it leaves alone, with the reason: changes, commits that are not pushed, or a split. **Fix with an agent** starts an agent on that machine that brings it level and loses nothing.
- **Settings:** Network, Dictation words, Read aloud, This device's key, Debug log, Servers.
- **Toasts:** one at a time over the terminal; the connection comes first, then bells, summaries, uploads.

## The bottom bar

The big mic sits in the middle; everything else is one tap on either side.

| Button | What it does |
| --- | --- |
| ✎ Editor | Write or edit a whole message, then send it in one go |
| ⌶ Select | Freeze the window and select text precisely (see Select mode) |
| ⋯ Keys | Open the key wheel: esc, tab, ctrl, arrows, ^C and friends |
| Mic | Tap to dictate, tap to stop; on-device only |
| Speaker (top bar) | Tap: reads the window's last "Next:" line. Hold: summarizes the agent's whole last reply (its exact text when the page has it, else the screen) on your summary model (⋯ → Settings → Read aloud: Mac mini, Grok, or a custom endpoint), then reads it. Both use the Mac mini's natural voice (Kokoro, picked in ⋯ → Settings → Read aloud) when the hub's summary.env has ET_TTS_URL (ET_TTS_MODEL picks another speech model), else the phone's voice. Tap again to stop or cancel |
| ✨ Copilot (key row) | Swaps the terminal for this window's whole agent session, read from its transcript in the Logbook (Claude's also from the machine it runs on when the Logbook is out of reach; not for a session set to **Do not record**: no transcript): every step (your prompt, the agent's reply), nothing cut off. Tap steps to include them (☑ Select: latest, last 3, all). Swipe to another window and tick steps there too: ticked steps from every window go to the model together, labeled by window and machine. pick Mac mini or Grok, then Summarize, Ask or Draft prompt. While Copilot is open, the mic types into its instruction box instead of the terminal. Drafts open for editing; nothing reaches the agent until you tap Send. Tap ✨ again to go back |
| Paste | Appears when the clipboard has text; pastes in one tap, no prompt |
| Image | Send a screenshot or photo; its path is typed into the window. On iPhone it's at the top of the ⋯ key wheel; on iPad it's on the key row |
| ⏎ | Press Enter |

## Gestures

Two fingers move you around; one finger is for the text.

| Gesture | Result |
| --- | --- |
| Two fingers up / down | Scroll back through history; the keyboard tucks away |
| Two fingers left | The next session that needs you, then down the list |
| Two fingers right | Back to the one before |
| Tap the terminal | Bring up the keyboard |
| Long-press text | Select it, with a Copy menu |
| Tap the title | The list of all sessions, to go to any of them |
| Long-press the title | Rename, move or end the session |

In full-screen programs like vim or htop, two-finger scrolling scrolls inside the program instead.

## Talking and typing

Speak, type, paste, or send a picture; it all lands in the window you're looking at.

- **Mic:** tap, talk as long as you like (pauses don't lose anything), tap to stop. Your words appear live in a bubble, then go into the terminal without pressing Enter.
- **Edit after dictating:** when dictation ends, an **Edit** button appears. Tap it to move the text into the editor; ignore it and the text stays put. Text with an emoji, a line break or an accent typed as its own mark gets no Edit button: the terminal could not take it back exactly.
- **Keyboard mic:** the iPhone keyboard's own dictation works too, with the same Edit button.
- **Names (repos, files, tools):** E.T.'s mic learns the names on your servers: git repos and their files on every machine, session names, and odd words on screen. Say "key row dot swift" and you get `KeyRow.swift`; in a Claude window, "at source slash auth dot ts" becomes `@src/auth.ts`. Add your own under **⋯ → Settings → Dictation words** (with "sounds like" for names it keeps mishearing); the same screen has a box to try a transcript. Two quicker ways to add names: on that screen, tap the mic next to "sounds like" and say the name the way you normally do; or after tapping **Edit**, fix a misheard name in the editor and tap the **Learn** chip that appears above the text. The keyboard's mic can't be taught names; only E.T.'s mic.
- **Editor (✎):** a roomy box for longer messages. Send, or long-press Send for *Send without Enter*. Multi-line text reaches Claude as one message. The text stays in the box until the terminal has it. If it did not get there, a notice offers **Copy** and **Try again**. If the connection broke while it was sent, look in the terminal first: **Type it again, without Return** puts it at the prompt and sends nothing. The **Message** field of a page and a Copilot draft do the same; when you have left them, an alert has the text.
- **Key wheel (⋯):** spin it, tap a key, and it stays open for repeats. Long-press **ctrl** to lock it on. Long-press ⋯ to swap between the Shell and Claude key sets (Claude windows get esc, ⇧tab, 1 2 3 automatically).
- **Paste:** one tap, no permission prompt; multi-line pastes arrive as one block.
- **Images:** pick a screenshot and E.T. uploads it to the machine the window is running on, then types its path. Add a question and send it to Claude.

## Select mode (⌶)

Select mode freezes the window as text, so output can't scroll away while you pick exactly what you want; whatever you select is copied automatically.

| Do this | Get this |
| --- | --- |
| Tap | A whole word, path, URL, or flag |
| Double-tap | The line |
| Triple-tap | The block: a full Claude reply or a command's output |
| Long-press and drag | Any range, with iOS handles and magnifier |
| Volume up / down | Move the chosen end one letter; hold to keep going |
| Volume up and down together | Swap between moving the Start and the End |

The toolbar adds **One line** (joins wrapped lines, handy for long commands), **Editor** (quote the selection back to Claude), and **Screen** (select everything visible). Swipe two fingers to leave select mode and paste in another window.

## Sessions

Home ranks the sessions of every machine, and two fingers move through them in that order. When another agent calls, it is one swipe left.

- **New agent (+ on Home, ⋯ → New session…, ⌘T):** say or type what it must do, tap the project, tap **Start**. The projects are the git repositories in the home folders of your machines, the one used last first; each knows its machine and folder. The agent and the machine are below the list. Antigravity CLI starts with **Skip permissions** on: it runs every tool without asking you. Turn it off and it asks; this device keeps the switch for the next start. With no words, the agent waits at its prompt. Close the sheet and your words are still there the next time. The first time in a folder, Claude asks in the terminal if you trust it.
- **A shell, a command, or another folder:** + → **Another machine, folder or command…**
- **Send a photo or a file from any app:** Share → **E.T.** → the agent. The order is the one of Home. The file goes to the agent's machine and its path stands at the prompt, without Enter: open E.T., add your words, send. A file too large for the share sheet waits under **⋯ → Files → From the share sheet** until its machine is connected; a send that failed there has **Retry**, and a swipe discards it.
- **Files that agents send you (etd 0.0.53 or newer on their machine):** an agent runs `etd send <path> <your device>`, and the file waits on its machine for 7 days. Your iPhone or iPad gets a push; a tap opens **⋯ → Files → Received** and fetches it. Received lists what waits (a tap fetches it, a swipe discards it) and what is on this device (a tap: Quick Look; the menu: **Share…**, **Save to Files…**, **Delete**). Once fetched, the machine forgets it: the copy on this device is the one left. A machine with an older etd shows nothing there.
- **Send a link or selected text:** Share → **E.T.**, change the text if you like, then **An agent** (it stands at the agent's prompt without Enter, for you to finish and send) or **New Board task** (a task for anyone; the text is its description).
- **While a file goes:** a bar at the top shows how much of it has gone and whether the path is direct or through a relay. **Cancel** stops it at once.
- **Long-press a row on Home, or the title in a session:** send the agent a message, rename, move or end the session, look at it without typing, copy its name. A managed Pi has **Close** in place of end, and no terminal actions.
- **Changes of a running agent:** the ± count beside a session's title, and **Changes · N files** in its long-press menu, show what its folder has changed so far, before it delivers: **Not committed yet**, or **Since this session began** with its commits. Tap a hunk's header or a line: it goes into the session's **Message** field. When other sessions work in the same checkout, the page says so: their edits are in it too. It shows only when there is something to show, never for a session on Do not record, and needs an etd after 0.0.52 on the session's machine.

## Managed Pi

A terminal Pi stays the default; Claude Code, Codex and the other agents start in their terminals as before. A managed Pi is for when you want the app to choose the model and fork the conversation.

- **Start one:** + → pick Pi as the agent and the project → **Run Pi: Managed, no terminal** → **Start**. The choice shows only where that machine's etd can run one; else it says why (off: `etd agents managed on`; no extension: `etd agents setup pi --write`; Pi older than 1.12). E.T. asks for it once; with no answer it asks again with the same start, so one tap never starts two. A message you wrote goes to it once; if nobody can say it arrived, it waits under its page for you to look. Leave the message empty to choose a model first. **Load the project's Pi settings** is off: the project's `.pi` extensions run as programs on that machine.
- **What goes where:** Pi runs on that machine as you, with your Pi login there. The app gets model names and providers, never a key. Its words go to the Logbook as a terminal session's do, under `managed/…`; **Do not record** holds: then the page shows no words, but still takes your message.
- **Model and thinking:** over the field. **Model** lists what Pi offers, by provider; before a switch E.T. shows the provider (and whether it changes, with its own login and bill) and says **Billing: unknown**: etd reports no prices or account limits for Pi. The page shows the new model only when Pi confirms it; a model Pi rejects changes nothing, and the note says why. **Thinking** picks a level; higher levels use more tokens. Both only while Pi is idle.
- **Usage:** "Used: 95k in · 4k out" is what this conversation used, as Pi counts it: no account limit, no price. When Pi reports nothing, it says **Usage: not reported**.
- **When a provider fails:** the page says what failed. Nothing switches by itself: send again, or **Choose another model…** and confirm.
- **Fork:** under one of your messages, **Fork from here…** shows what the fork keeps (the messages before it) and what it shares (the same checkout and branch: files are not copied, and no edit is taken back). **Fork** makes Pi go on in a copy of the conversation from before that message; your message is then in the field to change, and nothing is sent until you send it. **Cancel** changes nothing. The original stays as it was: the page links to it, and the original's Logbook page links to the fork. A fork is offered only while Pi is idle, for a message on the branch Pi is at, and never for a session that is not recorded. A fork stays with this Pi and its provider: it sends nothing to another agent, machine or provider.
- **Ended:** a managed Pi ends when you **Close** it, after 24 hours with nothing to do, when it is turned off, or when etd stops (an update, a restart). Its row stays for two days with how it ended. Nothing starts again by itself, also not after a restart or from an old link or notification. **Resume** on its page opens the conversation in a new Pi and sends it nothing.
- **Offline:** the page shows what the Logbook has; the controls wait for the machine.

## Notifications

E.T. pings your phone when something needs you, even when the app is closed. It needs a machine of your network that sends pushes (`ETD_NOTIFY_COMMAND`, with the APNs key of the app's team): the owner's builds have one. Other builds get no push yet, only the banners while E.T. is open.

- **A long command finishes:** any shell command that ran 15 seconds or more.
- **A milestone in a terminal (an etd after 0.0.53 on that machine):** select text in select mode (⌶; on the Mac, right-click a selection) → **Watch for this…**, such as "Listening on" or "Upload complete". Pick **Until it appears** or a time (15 minutes, 1 hour, 4 hours). That machine watches what the session prints from now on, without its colors (what is on its screen already does not count), and sends one notification; a tap opens the session. Home lists the watches under **Watching**, and the matches of the last hour; swipe one to **Stop**. A watch ends with its session, also when another session takes its name, and when etd restarts on that machine. While E.T. is open, the match is a banner instead, once.
- **Claude is done or waiting:** the notification quotes the start of Claude's last message.
- **An agent asks a question:** the notification shows it. Hold it for **Yes** and **Reply** (Face ID); the answer goes to the agent without opening E.T. If the agent has moved on, nothing is typed and E.T. tells you.
- **Tap the notification:** E.T. opens on exactly that window, even from the lock screen.
- **While E.T. is open:** no push; you get a buzz and a banner instead, and tapping the banner jumps to the window.
- **No pile-ups:** a newer alert from the same window replaces the older one.

## Widget

See who waits for you without opening E.T.

- **Add it:** hold a free place on the Home Screen → **Edit** → **Add Widget** → **E.T.** For the Lock Screen: hold it → **Customize** → **Lock Screen**.
- **What it shows:** the same order as Home: each question first, then who works and who has finished. The large one has the most room for the questions.
- **Tap a row:** E.T. opens on that agent. The small widget opens the one that waits, or Home.
- **How new it is:** the time is in the corner. The widget gets the news when a notification comes, when you leave E.T., and now and then. iOS decides how often. It does not refresh after you swipe E.T. away in the app switcher; open E.T. once and it does again.

## iPad and keyboard shortcuts

On a full-width iPad, Home is the sidebar: the same groups, with the open session marked. **Yes** and **Reply** work there while another agent is on the screen. The button at the top of the sidebar hides it, and E.T. remembers that; then Home has the whole window, as on the iPhone.

With a hardware keyboard an agent's page is ready to type in: **Return** sends, **⇧Return** makes a new line, **Esc** stops the agent. And:

| Keys | Action |
| --- | --- |
| ⌘[ / ⌘] | Previous / next session |
| ⌘1 … ⌘9 | The first … ninth session of the list |
| ⌘R | Page or terminal |
| ⌘T | New agent or session |
| ⌘K | Open the editor |
| ⌘\\ | Show or hide the sidebar |

Hold ⌘ anywhere to see the list. In a terminal, every other key, including Ctrl and Esc, goes straight to it.

## E.T. for Mac

The sidebar is Home: what waits for you, with **Yes** and **Reply**, then who works, who finished, and what you have seen. Under that are the quiet sessions and the files. The ▤ button shows the list by machine. Drop files on a session or on a machine's name to send them there.

An agent's Board question shows its choices there too. Right-click a session for **Changes · N files…**: what its folder changed so far, as on the iPhone.

As on the iPhone, the sidebar has **N Board tasks for you** (it opens the Board) and **N closed sessions** with **Restore**: what the hub's 15-minute checkpoint has that no longer runs. **Restore** starts those again and leaves running ones alone; **Hide** (in the row, or by right-click) stops offering them.

Right-click a session → **Open View Only** for a window that only watches: the terminal attaches read-only, the page answers nothing, and the bar at the bottom says *View only*. Nothing you type, paste, drop or click there reaches the session. **Open to Type** opens it in a normal window.

**Copilot** (✨ in the toolbar, on an agent's session) is the iPhone's: the session's exchanges from the Logbook as steps to tick, then **Summarize**, **Ask** or **Draft prompt** on the Mac mini's model or Grok. Steps ticked in other sessions go along. A draft is sent into the session from there. Its instruction and an unsent draft stay with the session, on the iPhone too, after a dropped connection or a relaunch.

An agent opens as a page. The button beside **+** changes to its terminal and back, and E.T. remembers that for this session. On a page, **Return** sends, **⇧Return** makes a new line, and **Esc** stops the agent.

**+** (⌘T) starts an agent: type what it must do, or say it (⇧⌘D), click the project, press **Return**. If you close the sheet, that window keeps the words until an agent starts with them. ⇧⌘T is for the rest: a shell, a command, or another folder.

A session has one terminal. If a second window shows it, the first one says so: **Show Here** moves it back. A managed Pi has none: its page is the same as on the iPhone, with **Close Managed Pi…** in the Session menu in place of **End Session…**.

The bell in the menu bar counts what waits for you. Click it for the same cards as the sidebar: **Yes** to an agent, a Pi dialog's choices, **Confirm** or **Deny**, **Accept** or **Read more**; **Open** (or **Reply**) brings the session forward. **New Agent…** and **Open E.T.** are at the bottom.


**Settings → Network** lists every member with how this Mac reaches it (direct, through a relay, or not connected) and its relays. **Revoke…** removes a member everywhere: its connections close within seconds, and it comes back only with a new invite. It runs `etd revoke` here, since this Mac holds the network key; this Mac and this app have no Revoke. The iPhone's **⋯ → Settings → Network** shows the same paths and relays, without Revoke.

**Settings → Dictation** is the iPhone's list of names that dictation spells right (with what you say for each), what was found on your machines, and a box to try a correction. After you fix a dictated name in a reply or a new agent's prompt, **Learn heard → name** chips save it.

**Settings → About → Check for Updates…** works once the build names its update feed and key (Sparkle); until then it says *Updates are not set up in this build*, and nothing checks.

| Keys | Action |
| --- | --- |
| ⇧⌘[ / ⇧⌘] | Previous / next session; two fingers sideways do the same |
| ⌘1 … ⌘9 | The first … ninth session of the list |
| ⌘R | Page or terminal |
| ⌘T | New agent |
| ⇧⌘T | New session: a shell, a command or another folder |
| ⇧⌘D | Dictate |
| ⇧⌘B / ⇧⌘L | Board / Logbook |
| ⌥⌘R | Refresh the lists |

## Behind the scenes

E.T. keeps the connection alive for you, so there's rarely anything to manage.

- **Opens where you left off:** launches straight into your network.
- **Reconnects itself:** after switching networks or coming back to the app, the last screen stays dimmed until it's live again.
- **When the hub sleeps:** if it does not answer within 4 seconds, E.T. connects through another of your machines and Home says so: *via gmktec (trigkey is asleep)*. A managed machine (someone you help) never stands in. The saved hub stays the one tried first, and while another machine stands in, the phone writes no push or Live Activity token there. Needs an E.T. build with etd c45a96c or newer; any etd on the machines.
- **Which build am I on?** At the bottom of the ⋯ menu, such as `b 10-15 21:45 · direct`.
- **Something off?** ⋯ → Settings → Debug log → Share.
