<img src="images/icon.svg" width="96" alt="">

# Moorings

Names for the tools that run on your Mac. `localhost:5183` becomes `https://my-tool.localhost`,
with a padlock, on this Mac only, and without an administrator password.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/window-dark.png">
  <img src="images/window-light.png" width="320" alt="The Moorings window: four tools with their names, three of them running">
</picture>

A menu-bar app and a command line over one list: see which tools are running, open one with a
click, start and stop them. It finds what is running already and suggests a name, so adding a
tool is one click too.

## Install

It runs on Macs with Apple silicon, on macOS 15 and later.

```sh
brew tap marckraw/moorings https://github.com/marckraw/moorings
brew install --cask marckraw/moorings/moorings
```

Or [download it](https://github.com/marckraw/moorings/releases/latest/download/Moorings.zip),
unpack it and move it to Applications. Either way it is signed, notarized by Apple, and keeps
itself up to date.

Open Moorings, click the sailboat in the menu bar and press Continue. macOS asks for your
password once, to accept the certificates the names get. Then add a tool. The names keep working
when the app is closed, and after a restart.

Point at a tool to start it, stop it, copy its address or change it. To start one, Moorings needs
its folder and its command, such as `pnpm dev`. It suggests both from the project's files, and can
start the tool at login too. A tool that has a login agent of its own is started and stopped
through that one, which stays as it is.

To remove it, run `moorings uninstall` first: that stops the router and takes back the trust. Then
`brew uninstall --cask moorings`, or move the app to the Trash.

In Safari, names ending in `.localhost` are reported to open from macOS 26 on. It is tested on
macOS 27 with Chrome and Safari's engine.

## In the terminal, and for coding agents

Turn on “moorings” command in Terminal in the app's menu, behind the three dots. Homebrew has done
it already.

```sh
moorings found                      # what is running and could have a name
moorings add my-tool 5183           # a name for it
moorings add my-site 5200 --in ~/Projects/my-site --run "pnpm dev --port 5200 --strictPort"
moorings start my-site              # comes back when it answers, or says why it doesn't
moorings log my-site
```

`moorings` by itself shows the rest. Everything answers in JSON with `--json`, and ends with 0 when
it worked.

Turn on Skill for coding agents in the same menu, and an agent knows all this: ask it to give your
dashboard a name, or to keep it running. It is [one page](skills/moorings/SKILL.md), linked into
`~/.agents/skills` and `~/.claude/skills`, which is where Claude Code, Codex and opencode look. It
tells them to leave to you what is yours to decide, such as what starts at login.

## How it works

```
browser ── https://my-tool.localhost ──▶ launchd's sockets ──▶ the router ──▶ localhost:5183
                                         127.0.0.1 and ::1
                                         ports 80 and 443
```

- **The name.** macOS sends every name ending in `.localhost` to this Mac by itself. No hosts
  file, no DNS server.
- **The ports.** macOS lets an ordinary program listen on ports 80 and 443 only on *every*
  network at once, which would show your tools to the whole Wi-Fi. launchd can open them on this
  Mac's own addresses for an agent of your own user. So launchd opens them, and hands them to
  the router: nothing is reachable from outside, and nothing runs as root.
- **The padlock.** On first use Moorings makes two certificates. Your Mac trusts the first, whose
  key is thrown away as soon as it has signed the second. The second can only sign for names
  ending in `.localhost`, and browsers and macOS check that. So even with its key, which only your
  user can read, nobody can pose as a website to you.
- **A change.** The router looks at the list of tools for every request, so a change counts at
  once and nothing restarts.
- **Starting a tool.** launchd runs it, through your own login shell, so it finds the same Node or
  Python as your terminal does. What it prints goes to `~/Library/Logs/Moorings`.
- **Finding tools.** Moorings asks macOS which of your programs listen on a port, and connects to
  none of them. Apps, databases and macOS itself are left out.
- **Strangers.** Only registered names go anywhere. A web page that points a name of its own at
  your Mac gets a 404.

The list of tools is one file you can read and edit:
`~/Library/Application Support/Moorings/tools.json`.

## Working on it

You need Xcode 26 or newer, and Go (`brew install go`).

```sh
./scripts/make-app.sh --install                               # builds the app, puts it in ~/Applications and opens it
swift build && swift test                                     # --disable-keychain, if a password dialog comes up
(cd router && go test ./...)
MOORINGS_PICTURES=/some/folder swift test --filter Pictures   # draws the window's states
MOORINGS_LIVE=8000 swift test --filter Live                   # through the real router, to a server on that port
```

`Sources/MooringsCore` is the list, what is running, and everything that talks to launchd;
`Sources/MooringsUI` is the window, and `Sources/moorings` the command. `router` is what listens on ports 80 and 443: some 500 lines of
Go with nothing but its standard library. On GitHub, `scripts/try-names.sh` tries all of it
together on a Mac that is thrown away afterwards.

### Releases

Every push to `main` is checked, and when it changed the app it is released by
`.github/workflows/release.yml`: signed with a Developer ID, notarized by Apple, and put on GitHub
with a feed. Installed apps look at that feed every four hours, download what is new and swap
themselves for it while their window is closed. [Sparkle](https://sparkle-project.org) does that
part, and takes only a download signed with the release key.

The version is `VERSION` and the number of commits: `0.1.42`. `scripts/set-up-releases.sh` gives
a repository the secrets for it, once. An app you build yourself doesn't update itself.

## Others worth knowing

- [portless](https://github.com/vercel-labs/portless) starts your dev servers and names them, on
  macOS, Linux and Windows. A better fit for a repository a team shares.
- [Localias](https://github.com/peterldowns/localias) and
  [puma-dev](https://github.com/puma/puma-dev) name local servers from the command line.
- [Doorplate](https://github.com/junjuny0227/Doorplate) is a menu-bar app that tells you which
  project each open port belongs to.

Moorings is for the handful of tools that live on one Mac for good: each with a name, all in one
list.

## License

[MIT](LICENSE)
