# CleanPeek

**Question:** What can I delete safely to free up space?

<p align="center"><img src="../screenshots/cleanpeek-items.png" width="320" alt="CleanPeek: the startup disk now and after cleaning, and groups of things that can go"></p>

## What it shows
The startup disk now and **after cleaning** what is ticked, then everything CleanPeek found, in groups. Each item says
what it is, how big it is, why it is safe (or worth a look), and what happens to it. Safe items are ticked for you; your
own files never are. Nothing is removed until you press **Clean…** and confirm.

| Group | What it finds | Safety | What Clean does |
|---|---|---|---|
| **Caches and logs** | Each folder in `~/Library/Caches` (app caches), `~/Library/Logs`, crash reports. Protected caches (iCloud, CloudKit, MacPeek's own) are never listed. | Safe | Deletes the contents, keeps the folder. A cache whose app is running is listed unticked, with a note. |
| **Trash and installers** | The Trash (needs Full Disk Access), `.dmg`, `.pkg`, `.xip` and `.iso` files in Downloads | Review | Empties the Trash; installers go to the Trash (ticked when older than 30 days) |
| **Developer files** | Xcode DerivedData, Previews, Products, old Archives, iOS/watchOS/tvOS DeviceSupport (the newest per platform is kept), unavailable simulators, simulator runtimes no simulator uses, Homebrew, npm, yarn, pnpm, bun, deno, pip, uv, poetry, SwiftPM, CocoaPods, Carthage, Gradle, Maven, Cargo, Go build caches, Playwright/Puppeteer browsers, JetBrains and VS Code caches, the Hugging Face cache, and `node_modules`, `.build` and `target` folders of projects untouched for 30 days | Safe (most), Review (archives, runtimes, pnpm store, Maven, Hugging Face) | Deletes; simulators and runtimes through `xcrun simctl` |
| **Unused apps and leftovers** | Apps not opened for 6 months (Spotlight's last-used date), with their support files; files in `~/Library` left by apps that are no longer installed | Review | Trash. Apps installed for all users that you cannot move are shown but not removed. |
| **Backups and mail** | iPhone and iPad backups, Mail's attachment copies (need Full Disk Access); Time Machine local snapshots as a note | Review / Safe | Backups go to the Trash; Mail's copies are deleted (Mail downloads them again) |
| **Large and old files** | Your files of 500 MB or more outside `~/Library`, with when they were last opened | Yours | Trash, never ticked for you |
| **Duplicates** | Identical files of 10 MB or more (same size, then the same SHA-256). One copy is always kept: not the one in Downloads or Desktop, else the shortest path, else the newest. | Yours | The other copies go to the Trash |
| **Containers and models** | Docker images, volumes and build cache (`docker system df`), Ollama and LM Studio models | — | Not removed here: **Open ContainerPeek** / **Open ModelPeek** |

The footer shows what is ticked; the **…** menu ticks the recommended items or none, scans again, turns on the schedule
and shows recent cleans. After a clean, a message says what was deleted and what went to the Trash (empty it to get that
space back too). Items that went are removed from the list; the rest stay tickable without a new scan.

**Can't be cleaned from here** lists what your account may not remove, found while the sizes are measured: files in a folder
another account owns (most often left by a command run with sudo, as in an npm cache), locked files, and folders macOS
won't open. Each has its reason and, where there is one, a Terminal command to copy (`sudo chown -R "$USER" '<path>'` or
`chflags -R nouchg '<path>'`; neither deletes anything). None of it is ticked or counted. A folder that is only partly
blocked stays in its group with the size that can go, and a clean removes that part. **Check Again** scans again.

## Safety
- A clean uses **item ids from the latest scan**. A scan older than 6 hours, or ids from another scan, are refused.
- Before removing anything, each path is checked again: it must be inside your home folder (apps: inside an Applications
  folder), written in its plain form, not a symbolic link, and not a protected folder (Documents, Desktop, Library
  itself…). One of your own files that changed since the scan (modification date) is skipped.
- Caches, logs and build files are **deleted** (they come back by themselves). Everything else goes to the **Trash**.
- Nothing needs administrator rights and CleanPeek never asks for them.
- Every clean is logged (`~/Library/Application Support/MacPeek/clean-log.json`, last 50, readable only by you): what,
  how big, deleted or trashed, by whom (you, the schedule, or MacPeek Remote) and free space before and after.

## Schedule (off by default)
**… ▸ Clean safe items automatically**: weekly or monthly. A scheduled clean removes only items that are **Safe**, ticked
by default and have no note, and that are deleted rather than trashed (caches, logs, build files, unavailable
simulators). It never touches your own files or the Trash. The first run is one interval after you turn it on.

## Low-disk alert
**Settings ▸ Alerts ▸ The startup disk is almost full** (on, below 10 GB; 5, 10, 20 or 50 GB) alerts once per episode,
says how much the last CleanPeek scan found that can go safely, and **Open CleanPeek** (or clicking the notification)
opens CleanPeek. DiskPeek's startup-disk card has a **Free up space…** button.

## How it works
- Scans only when CleanPeek opens and the last scan is older than 6 hours, when you ask, from MacPeek Remote, or for
  the schedule. The first scan takes up to a minute; later ones are quicker. Sizes are allocated sizes (what you get
  back), measured without following symbolic links.
- The home walk skips `~/Library`, hidden folders and app or photo library packages, and stops after 2 million entries.
- Last-opened dates come from Spotlight (`kMDItemLastUsedDate`); running apps from `ps`; installed apps from Launch
  Services; simulators from `xcrun simctl list -j` and `xcrun simctl runtime list -j` (only when the developer tools are
  installed); snapshots from `tmutil listlocalsnapshots /`; Docker from `docker system df` when Docker is installed.
- **Full Disk Access** is optional, and decides which folders CleanPeek opens. macOS guards Downloads, Desktop,
  Documents, other apps' data, Mail and iPhone backups with a permission prompt. Without Full Disk Access CleanPeek
  never opens them, so a scan never sets off a prompt: they are listed as "left alone" and a note offers **Open Full
  Disk Access settings…**. With it, they are read like any other folder. This matters most on a Mac running
  `macpeek-agent`, where nobody is there to answer a prompt (see [docs/agent.md](../agent.md#full-disk-access)).
- Caches of Apple apps that hold personal data (Music, TV, Photos, Mail, Messages, Safari, Contacts, Calendar, Notes
  and similar) are never opened, with or without Full Disk Access: opening them asks for permission, and their apps
  manage them.
- **One folder can't stop a scan.** Each folder is measured on a thread of its own; one that reads nothing for 90
  seconds (a read macOS holds open, a cloud or network folder) is skipped and listed as "did not answer", and the scan
  goes on. A big folder that keeps reading is never cut off. The home walk does not cross into other disks or network
  volumes, and does not open cloud folders whose files are not downloaded.

From MacPeek Remote the report is `clean.report`, the log `clean.history`, and a clean `clean.run` with a scan id and
item ids, which needs the Mac's **Allow actions** switch and is recorded in the activity log. See
[docs/remote.md](../remote.md).

## Fact versus inference
Sizes, dates and paths are read from the file system. Whether something is safe to remove is CleanPeek's judgement,
from where it is (a cache folder, a build folder) and how tools treat it; that is why items are graded Safe, Review or
Yours and only Safe ones are ticked. "Not opened for 6 months" relies on Spotlight, which may have no date for files on
excluded or unindexed folders; such files are not called old.

## Verified against
macOS 27.2 (Apple silicon): a read-only scan of a developer Mac (73 items, 14.3 GB recommended) and the unit tests in
`Tests/CleanPeekKitTests`, which scan and clean a temporary home folder.
