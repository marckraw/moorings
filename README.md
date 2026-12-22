# Moorings

Names for the tools that run on your Mac. `localhost:5183` becomes `https://my-tool.localhost`,
with a padlock, on this Mac only, and without an administrator password.

> [!NOTE]
> Early. The router and the command line work; the menu-bar app is being built. What is next is
> in the [issues](https://github.com/marckraw/moorings/issues).

## Try it

Moorings uses two programs from Homebrew: [Caddy](https://caddyserver.com) carries the requests,
[mkcert](https://github.com/FiloSottile/mkcert) makes the certificates.

```sh
brew install caddy mkcert
mkcert -install              # once: this Mac trusts its own certificates (asks for your password)

git clone https://github.com/marckraw/moorings.git && cd moorings
swift build -c release

.build/release/moorings add my-tool 5183
.build/release/moorings install          # starts now and at every login
open https://my-tool.localhost
```

`moorings list` shows each name, its port and whether anything answers there. `moorings remove
my-tool` forgets one, and `moorings uninstall` stops it all. It needs macOS 15 and Swift 6.
Names ending in `.localhost` open in Safari from macOS 26 on; Chrome and Firefox don't depend on
the version.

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
- **A change.** Adding a tool writes a new configuration and restarts the router. launchd holds
  the sockets meanwhile, so a request that comes in that moment waits and is not refused.
- **Strangers.** Only registered names go anywhere. A web page that points a name of its own at
  your Mac gets a 404.

The list of tools is one file you can read and edit:
`~/Library/Application Support/Moorings/tools.json`.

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
