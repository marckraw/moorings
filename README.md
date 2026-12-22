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

> [!NOTE]
> Early: you build it yourself for now. What is next is in the
> [issues](https://github.com/marckraw/moorings/issues).

## Try it

Moorings uses two programs from Homebrew: [Caddy](https://caddyserver.com) carries the requests,
[mkcert](https://github.com/FiloSottile/mkcert) makes the certificates.

```sh
brew install caddy mkcert
mkcert -install              # once: this Mac trusts its own certificates (asks for your password)

git clone https://github.com/marckraw/moorings.git && cd moorings
./scripts/make-app.sh --install     # builds the app, puts it in ~/Applications and opens it
```

Click the sailboat in the menu bar, press Start once, and add a tool. The names keep working
when the app is closed, and after a restart.

Point at a tool to start it, stop it, copy its address or change it. To start one, Moorings needs
its folder and its command, such as `pnpm dev`. It suggests both from the project's files, and can
start the tool at login too. A tool that has a login agent of its own is started and stopped
through that one, which stays as it is.

The same from the command line:

```sh
swift build -c release && cd .build/release
./moorings found                    # what is running and could have a name
./moorings add my-tool 5183
./moorings install                  # starts the router, now and at every login
open https://my-tool.localhost
```

`moorings add my-tool 5183 ~/Projects/my-tool "pnpm dev"` adds one that `moorings start` and
`moorings stop` work on. `moorings` by itself shows the rest. It needs macOS 15 and Swift 6.
In Safari, names ending in `.localhost` are reported to open from macOS 26 on. It is tested on
macOS 27 with Chrome and Safari's engine.

## How it works

```
browser ── https://my-tool.localhost ──▶ launchd's sockets ──▶ router (Caddy) ──▶ localhost:5183
                                         127.0.0.1 and ::1
                                         ports 80 and 443
```

- **The name.** macOS sends every name ending in `.localhost` to this Mac by itself. No hosts
  file, no DNS server.
- **The ports.** macOS lets an ordinary program listen on ports 80 and 443 only on *every*
  network at once, which would show your tools to the whole Wi-Fi. launchd can open them on this
  Mac's own addresses for an agent of your own user. So launchd opens them, and hands them to
  the router: nothing is reachable from outside, and nothing runs as root.
- **A change.** Adding or removing a tool reloads the router in place, through a control file
  only your user can open. Requests to the other tools carry on.
- **Starting a tool.** launchd runs it, through your own login shell, so it finds the same Node or
  Python as your terminal does. What it prints goes to `~/Library/Logs/Moorings`.
- **Finding tools.** Moorings asks macOS which of your programs listen on a port, and connects to
  none of them. Apps, databases and macOS itself are left out.
- **Strangers.** Only registered names go anywhere. A web page that points a name of its own at
  your Mac gets a 404.

The list of tools is one file you can read and edit:
`~/Library/Application Support/Moorings/tools.json`.

## Working on it

```sh
swift build && swift test                                     # --disable-keychain, if a password dialog comes up
MOORINGS_PICTURES=/some/folder swift test --filter Pictures   # draws the window's states
MOORINGS_LIVE=8000 swift test --filter Live                   # through the real router, to a server on that port
```

`Sources/MooringsCore` is the list, what is running, and everything that talks to launchd;
`Sources/moorings-router` takes launchd's sockets and becomes Caddy; `Sources/MooringsUI` is the
window.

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
