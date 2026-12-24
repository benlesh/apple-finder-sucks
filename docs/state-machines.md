# State machines

Anything with more than a simple on and off goes in a finite state machine, in the spirit of XState. The graphs are drawn from the rules the app runs: open `machines/index.html`.

## The pieces

- A **machine** is data: states, and rules that say which event leads where. `machine.next(state, context, event)` is a pure function.
- The **context** is the machine's values, such as the path or the selection.
- A **rule** can have a guard (`if`) and steps (`do`). Steps change the context and ask for effects. Rules are tried in order and the first that fits wins.
- `to:` enters a state, even the current one again. Without `to:` the machine stays, and timers and work carry on.
- A state can **run work** or have a **timer**. Both stop when the state is left, and a late answer is dropped.
- A **`MachineActor`** (`Runner` in each machine) runs it. Views read `state` and `context` and send events. The app carries out effects and reports back with events.

| Machine | Decides |
|---|---|
| Folder | Going places, history (searches included), loading, sorting, selection |
| Git | Reading the branch and file marks, and reading them again after changes |
| Git menu | Opening, reading the details, finding a branch |
| Git action | One thing at a time in each repository, asking first when work could be lost |
| Commit window | Choosing files, the message, committing, trying again after a failure |
| Git in the side panel | Preview, Diff, History or Blame, and reading it again after changes |
| History | Which commit is chosen, and what it changed |
| Search | Waiting for a pause in typing, searching, results |
| Naming a file | New Folder and Rename |
| Path and search bar | Typing a path or a search, suggestions, errors |
| File job | Ask, do it, show an error. One per change to files |
| Archive | Extracting archives one after the other, or making one: progress, passwords, errors, stopping |
| Dragging a tab | Reorder, pull out, carry a window |
| Side panel | Preview open, closed or automatic |
| App update | Check for Updates, or a quiet daily check: ask, download, install, restart |
| Installer | The app installing itself: dragging or clicking, settings, throwing away the download |
| Disk space | Measuring a folder once, going in and out of its folders, the largest files |
| Sort options, Notice, Player | Small ones |

Left as plain values: settings, the list of tabs, panel widths, hover and drop highlights, and Quick Look being open.

## Changing one

1. Edit it in `Sources/FilesLogic`. Add a new one to `AllMachines.swift` and give it a test.
2. Run `scripts/graphs.sh`. It redraws the graphs and lists the ones that changed. Needs Node; the first run installs the pinned Graphviz layout package.
3. Run `swift test`. It fails when a saved graph is out of date.
4. Look at the changed graphs. Claude shows them to Ben every time.

## What the tests prove

For every machine, the tests check that each state can be reached and left, that each event is handled, and that no rule is hidden behind another. Then they try every sample event in every situation that can be reached and check promises such as "results never belong to an older question".

This is complete for the sample events and starting points in `LogicTests.swift`, not for every possible input. It says nothing about the code that carries out effects, such as AppKit drawing and dragging.
