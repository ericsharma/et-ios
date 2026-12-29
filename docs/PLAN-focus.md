# PLAN-focus: open E.T. and see who needs you

Dec 22, 2026 · design audit and plan for iPhone, then iPad and Mac.
Status: P1 to P4 work (the owner tried them, Dec 22 and 23; P2 from the card on
Home, the lock screen is not tried yet). P5 is on the iPhone (Dec 23): pushes
wake its widget, as etd's log shows. D3 and D6 are built after it: an agent
opens as a page, and there are no tabs. D7 is built for the iPad (Dec 23) and
for the Mac (Dec 24): the same, with Home as the sidebar.

The owner's words: the main view should be the agents, from most to least
active. By machine can be a toggle. "I often find myself uselessly swiping to
find whatever agent session I actually need to focus on."

## 1. What the audit found

E.T. is organised by **where** a session runs. The owner looks for **who needs
an answer**. Every strong finding below is this one mistake in another place.

| # | Finding | Where | Weight |
|---|---|---|---|
| F1 | Home has one section per machine, the hub first. Nothing is ranked. An agent that waits can be the last row | `MachinesView.body` | strong |
| F2 | The two-finger swipe, the tabs and ⌘1–9 use the same order, and they stop at every idle shell. This is the cause of the useless swiping | `SessionController.syncPages`, `switchWindow` | strong |
| F3 | A row does not say what the agent does or wants: title, session name, idle time. Some agents are all called "Claude Code" | `MmSessionRow` | strong |
| F4 | "Who needs me" is spread over the red dots, a 4 s toast, the ⋯ badge, the Board's For you, the Board's Agents, the widget and pushes. The list the owner asks for exists: ⋯ → Logbook → Now, needs-you first. It is two levels deep | `LogbookPlaces.cards(.now)` | strong |
| F5 | A push says "Claude is waiting for you". It does not show the question, and it has no answer button. Only Board pushes have buttons | `et-notify` (nixos-config), `Push.becomeDelegate` | strong |
| F6 | "It is done" and "it asks you something" are the same state. Only a permission prompt is `needs-you`. The Logbook's `said` is the first line of a reply; a question is usually the last | etd `hook.rs` (`Stop`, `Notification`), `overview.rs` (`one_line`) | strong |
| F7 | In a session, the machine is the first and boldest word. Its menu opens the first session of another machine, whatever that is | `SessionView.mmTitle`, `openMachine` | strong |
| F8 | **+** asks for the machine first. It has no project: every agent starts in the home folder, because the app always sends `cwd: nil` | `MmSpawnSheet`, `Iroh.swift` `mmSpawn` | strong |
| F9 | A long reply is read as terminal text on a phone: narrow tables, no headings, copy by selection. The clean transcript exists, but only as Copilot's tick list | `WindowPager`, `CopilotView` | strong |
| F10 | To send a photo or file to an agent: pick a machine, then a session, both in machine order | `ShareView`, `SharedFilePicker`, `SendFileSheet` | medium |
| F11 | The widget counts Board tasks. An agent that waits is not in it | `BoardWidget`, `BoardModel.feedWidget` | medium |
| F12 | The Mac and iPad sidebars have the order of F1 | `Sidebar`, `WindowSidebar` | medium |

### Looked at, no change needed

- **Key row, select mode, Copilot, read aloud:** they act on the session on the
  screen. Machine order does not touch them.
- **Files:** already newest first, over all machines.
- **Board tasks and Logbook projects:** already by project.
- **Browser:** a page belongs to a machine, so machine first is right there.
- **Settings and Network:** rarely opened. Network is about machines.

## 2. Rules

1. **Need first, place last.** A list of agents is ranked by need. The machine
   is small text.
2. **One ranking, everywhere.** Home, swipe, tabs, ⌘1–9, the share sheet and
   the widget use the same function.
3. **Say what it wants.** A row or a push shows the agent's own words.
4. **Nothing moves under a finger.** §3.2.
5. **Quiet things are folded, not gone.** One tap shows them.
6. **Never guess.** With no known state, the row says only when it was last
   active (PLAN-multi-agent, principle 3).

## 3. The design

### 3.1 Home

One list, newest first in each group:

1. **Asks you:** a card with the question, **Yes**, **Reply** and the mic.
2. **Working:** one row, with its last line.
3. **Done:** finished, and not opened since.
4. **Read:** agents active in the last 24 h, already opened (the time of the
   last visit is kept on the device).
5. **Quiet:** one folded row: shells, and agents with no activity for 24 h.

- The heading counts: "2 wait for you". "Hi Isabel 👋" stays.
- Title: nickname, else the Board task, else the terminal's title, else the
  Logbook headline, else the session name. Never "Claude Code".
- Second line: last words · project on machine.
- Board changes to confirm and work to review are cards in group 1. Tasks for
  you are one row: "3 tasks for you" → Board.
- A button at the top switches to **By machine** (today's screen). The app
  keeps the choice.
- Long-press has the same actions as today.

### 3.2 Swipe

- The ring is groups 1 to 4. Quiet sessions are not in it.
- The order is fixed when a session opens from Home. It does not change while
  the owner swipes.
- One exception: an agent that starts to ask goes directly after the current
  session. So **one swipe left goes to the agent that needs you**, and one
  swipe right goes back.
- When another agent asks, a bar under the header stays until it is answered:
  "Next: App icon sizes asks you". It replaces the 4 s toast.

### 3.3 Session

- Header: back, **title**, "project on machine" in small text, Read/Terminal,
  speaker, ⋯. A tap on the title opens the ranked list, to go anywhere without
  Home. The machine menu goes away.
- **Read** shows the conversation as a page: the owner's prompts, then the
  agent's text with headings, lists, tables and code blocks with Copy. Tool
  calls are one folded line. The key row and mic stay the same.
- **Terminal** is one tap away and does not change. Permission prompts, menus
  and programs that are not agents always open there.

### 3.4 Answers

- **Yes** is there only when the reply ends with one question that yes can
  answer. "A or B?" has only Reply.
- An answer goes to the exact message that was shown. If the agent has moved
  on, nothing is typed, and E.T. says so and opens the session. A written or
  dictated answer goes under its page, to send or change; a Yes is not shown
  as sent.
- A permission prompt never gets Yes or Reply outside the terminal: a typed
  line can pick the wrong item. Its card and push have only **Open**.
  The card says what the prompt wants (etd's `about`, Board #415).
- On the lock screen, Yes and Reply need Face ID (as Accept does today).

### 3.5 Start

**+** asks: what must it do (type or dictate), which project (last used first;
each project knows its machine and folder), which agent. "Another machine,
folder or command…" opens today's sheet.

## 4. Where the data comes from

- **Home needs no etd change.** The archive's `LogOverview` has every live
  Claude session on every machine: state, headline, last words, session name.
  Checked on a live network: it had every live Claude session, also from a
  machine without `etd hook`, and it answered in 11 ms. It also had an ended
  session and two entries with one name, so the join below is necessary.
  `LogSessions` adds the folder and the project.
- **The Board alone is not enough.** It knows only agents with `etd hook`. A
  machine without the hooks is missing. Use it for `needs-you` and the task.
- Join by machine and session name. The newest transcript under a name counts,
  if it is live and not older than its session. An older one can still say
  "idle", because its agent ended while etd was down.
- Agents with no transcript reader (Antigravity, Grok): the manymux idle time.
- **The question (step 2) goes in the overview**, because that answer is JSON
  and an extra field is safe. `LogMeta` is postcard, which is positional: do
  not add a field there. New fields: `ask` (the last question, at most 300
  characters), `ask_id` (the uuid of that message), `ask_yes`.
- The answer is a new request at the **end** of `Request`: session, `ask_id`,
  text. The agent's own machine compares `ask_id` with the transcript's last
  message, types the text, waits 300 ms, sends Enter (as `hook::wake`). Only
  the owner's devices may send it.

## 5. Steps

Each step is one app build. The owner tries it before the next one starts.

| Task | What | Findings | Needs | Size | Status |
|---|---|---|---|---|---|
| P1 | **Ranked Home and swipe.** `ETCore`: a pure `AgentRank` (group, order, ring with the "asks goes next" rule) with tests. App: Home, By machine button, swipe, tabs and ⌘1–9 in the new order, session header with the title first, ranked list on a tap | F1 F2 F3 F4 F7 | app only | M | DONE |
| P2 | **Question and answer.** etd: `ask` fields, the answer request, the question in the push. App: Yes / Reply / mic on the cards, buttons on the push, the "Next" bar | F5 F6 | etd release, deploys, app | L | DONE |
| P3 | **Read view.** Transcript as a page, Terminal one tap away, live while the agent writes | F9 | app only | L | DONE |
| P4 | **Start and send by project.** + with a project and a first prompt, `cwd` in `mmSpawn`; the share sheet and "Type into…" show the ranked agents first | F8 F10 | app only | M | DONE |
| P5 | **The rest.** Widget with who waits; iPad and Mac sidebars; the Agents section leaves the Board; decide if the iPhone tabs go | F11 F12 | app only | M | DONE on the iPhone, the iPad and the Mac; the tabs are gone |

P1 comes first because it needs no etd release and it fixes the swiping. Until
P2, Home cannot tell "asks" from "done": group 1 has only permission prompts
and Board items, and a finished agent shows its last words in group 3.

**P1 as built.** Two things are better than planned: every bell (an agent
finished or asks) puts its session one swipe left, not only a permission
prompt; and the ring starts with the opened session, so the first swipe always
goes to the most urgent other one. The Logbook's time counts, not manymux's
idle time, which a redraw resets.

**P2 as built.** The answer goes from the phone directly to the agent's
machine, not through the archive. A question also counts while a background job
of the agent runs, and it leaves the top after 24 h or with **Not now** (swipe
the card). A bell from an agent that does not ask keeps the 4 s banner. Not
detected: a half-typed line in the agent's input box; the answer goes after it.

**P3 as built.** The page follows the archive's transcript, so it needs no etd
change; it starts with the last 512 KB, and "Show earlier" loads more. It opens
at the start of the last answer. The terminal stays attached under it, at its
size. Text typed or dictated goes into a message field on the page, not into the
terminal's input line, which the page does not show. When the terminal shows a
menu with numbered choices, the page says so and sends nothing. Only agents with
a transcript (Claude) have the button.

**P4 as built.** A project needs no setting: a script on each machine lists the
git repositories in its home folder and when git last worked in them (0.05 to
0.15 s). The project on the screen stays the picked one, also when its machine
goes away: Start then waits, and never takes another project. The first prompt
is part of the agent's command line, so it names the session until the agent
sets a title. A prompt of one word, or one that starts with a dash, gets a space
before it: it is never a subcommand or an option. The share sheet has the order
of Home from the last time E.T. was open. After a restart of a machine,
`mm checkpoint restore` leaves the first prompt out and each agent continues its
last conversation in that folder (Board #130, nixos-config `71e9d2e`; before
that, only Claude did).

**P5 as built, iPhone.** The widget shows the top of Home, in the same order:
each question that waits, the Board changes to confirm, the reviews, then who
works and who has finished. It has the kind of the old "For you" widget, so one
that is on a Home Screen already becomes the new one. A question leaves it after
24 h and a change to confirm after 10 minutes, also with no news. The widget
never connects to a machine: the app leaves it the list when Home changes, when
the owner leaves the app, when a push arrives (`content-available`, nixos-config
`et-notify`) and when iOS allows a refresh (20 minutes at the earliest). That
refresh has its own short connection. With the app's normal connection, every
machine would hear "E.T. is open" and keep its next push to itself; that was so
in the old refresh. The Board on the iPhone and the iPad has no agents any more.
What only that list could do is now on a long press on Home: **Message…** and
**Copy name**. The Mac's Board kept the list until D7 (Dec 24).

**D3 and D6 as built, iPhone.** An agent opens as a page. The page button's
choice is remembered for that session and ends with it, because the next session
can have the same name. The terminal opens instead when the agent waits at a
menu or a permission prompt, also when Home does not know that yet: for the
first 3 seconds E.T. looks at the terminal's own screen. A new agent has no
transcript before its first prompt: the terminal shows, and the page takes its
place when it is there, but not while the terminal's keyboard is up. The same
after `/clear` in the terminal; `/clear` on the page says "New conversation"
and stays there. A session that is not recorded has no page. A page that is
opened again goes to the answer that came in between. What only a tab could do
is on a long press on the title: rename, move, end. **⋯ → New session…** is the
old + of the tabs. Not shown on a page: text or a photo that already stands at
the terminal's prompt; it goes with the next message.

**D7 as built, iPad.** Home is the sidebar, the whole of it: the groups, the
cards with **Yes** and **Reply**, the quiet row, or the list by machine. So the
owner can answer one agent while another one is on the screen, and no list shows
twice: with the sidebar hidden, Home has the window, as on the iPhone. The
session on the screen stands out in the list. It keeps its place there until the
owner leaves it, so a row does not go away under the finger; then it goes from
"Finished" to "Seen". The "Next" bar shows only when the sidebar does not have
the question (hidden, or by machine). An agent opens as a page and there are no
tabs, as on the iPhone; a narrow window is the iPhone's app. ⌘1 to ⌘9 are the
places in the list. With a real keyboard, a page is as quick as the terminal
was: the message field is ready when it opens, Return sends, ⇧Return makes a
new line, Esc stops the agent.

**D7 as built, Mac.** The sidebar has the Board and the Logbook at the top, then
the groups of Home with the same cards, the quiet row and the files; or the list
by machine (▤ in the toolbar, or View → Sessions by Machine). The rows and the
pages are the iPhone's own code (`App/HomeUI`), so the order, the questions and
the titles are the same everywhere. An agent opens as a page over its terminal;
the button in the toolbar or ⌘R changes that, and E.T. remembers it for the
session. **Refresh** is ⌥⌘R now. There are no tabs with the sidebar hidden: the
"Next" bar, ⌘1 to ⌘9 and a two-finger swipe do that work. While the pointer
moves over the list, and for 5 seconds after, nothing moves in it: a click on
**Yes** is for the card that was there. The Board window has no list of agents
any more. What only that list could do is on a right click on a session:
**Message…**.

**P4 as built, Mac.** **+** and ⌘T open the iPhone's own sheet
(`App/HomeUI/StartSheet.swift`): the words, typed or dictated (⇧⌘D), then the
project, the agent and the machine. Return starts, ⇧Return makes a new line. The
keys stay in the words after a click on a project. Each window keeps its words
until an agent starts with them. ⇧⌘T opens the second form: a shell, an agent or
a command, on any machine, in any folder. The two forms change into each other
with a link or the same keys.

### How the owner tests each step

- **P1:** open E.T. with several agents on more than one machine. The one to
  answer is at the top, or one swipe away. Try it for a day.
- **P2:** lock the phone, let an agent ask, answer Yes from the lock screen.
  Then answer one in the terminal first, and tap the old push: nothing is typed.
- **P3:** read one long reply with a table and code. Copy the code.
- **P4:** start an agent in a project by voice. Share a screenshot to it.
- **P4, Mac:** press ⌘T, type a task or say it, click a project, press Return.
  Then ⇧⌘T and Return: a shell.
- **P5:** put the widget on the Home Screen, large or medium. Lock the phone
  until an agent asks: the widget has the question, and a tap opens that agent.
- **D3, D6:** open an agent: its last answer is there to read. Tap the terminal
  button, leave, and open it again: it is the terminal. Tap the push of a
  permission prompt: the terminal with the menu. Go to the other agents with two
  fingers, the "Next" bar and a tap on the title, for a day.
- **D7, iPad:** open an agent from the sidebar, then answer another one with
  **Yes** in the sidebar: the page stays. Hide the sidebar: no tabs. With a
  keyboard: open an agent, type, press Return.
- **D7, Mac:** open an agent, then answer another one with **Yes** in the
  sidebar. Type a message on a page and press Return. Press ⌘R twice. Do a day
  without the tabs.

## 6. Decisions for the owner

| # | Question | Proposal |
|---|---|---|
| D1 | Which is on top: the agent that works, or the one that asks? | **The one that asks**, then the ones that work. The rest is from most to least active, as the owner said |
| D2 | What is Quiet? | Shells, and agents with no activity for 24 h |
| D3 | What opens in a session, Read or Terminal? | **Read** for agents, remembered per session (Dec 23) |
| D4 | Can the question be on the lock screen? It goes through Apple's push service, as the title does today | Yes, at most 160 characters |
| D5 | Yes from the lock screen for every question? | Yes, with Face ID; never for permission prompts |
| D6 | Do the tabs on the iPhone stay? | **No** (Dec 23). They were there in P1 to P5. Swipe, the "Next" bar and a tap on the title do the same work |
| D7 | iPad and Mac in the same way? | **Yes** (iPad Dec 23, Mac Dec 24). By machine stays there too: files are dropped on a machine's name |

## 7. What this changes in older plans

- **PLAN-multi-agent, principle 1** ("The terminal stays the agent's UI") and
  **D9** (no chat view in v1): P3 is the optional view that D9 leaves for later.
  It shows the transcript and sends text. It does not copy the agent's menus.
- **PLAN-ui-cleanup, rule 6 and U8** (one list of agents: the Board): the one
  list becomes Home. The Board keeps tasks, reviews, Autopilot and usage.
- **SPEC §5.0** (one ring of every session on every machine): §3.2 replaces it
  in P1.
- **The key row and the Logbook** stay as they are.

## 8. Risks

- **Wrong state.** Agents set their own state, and it can be old. The row always
  shows the time, and the terminal is one tap away.
- **"Asks" is a guess from text.** A missed question is a "Done" row with its
  last words, so it is not lost. A false one is a card too many.
- **The archive is off.** Home then uses the manymux list: newest first, no
  last words.
- **Battery.** The overview is asked every 5 s only while Home is on the screen
  (on the iPad also beside a session, while the sidebar shows).
