---
name: moorings
description: Gives a tool that runs on this Mac a name of its own, https://my-tool.localhost instead of localhost:5183, and starts, stops and restarts it through the Moorings app. Use it when someone wants a local tool, dashboard or dev server to have an address, to keep running or to start at login, when they mention Moorings or a .localhost address, or when you need to know what runs on this Mac and on which port.
---

# Moorings

Moorings is a menu-bar app that keeps a list of the local tools on this Mac. Each has a name, a
port and, if wanted, a command that starts it. You work on the same list with `moorings`.

If the shell doesn't find `moorings`, it is inside the app:
`/Applications/Moorings.app/Contents/Helpers/moorings`, or the same under `~/Applications`.

Add `--json` to any command to get JSON. Exit codes: 0 it worked, 1 it didn't, 2 the command was
mistyped. Errors go to standard error and say what is wrong. `moorings help` lists everything.

## Set up a tool

1. **Look first.** `moorings list --json` shows the tools there are and the state of `router`. If
   that isn't `running`, no name works yet: ask the person to open Moorings and press Continue. It
   needs their password, so don't try it for them.
2. **Pick a port that stays.** `moorings port` prints a free one. A name leads to one port for
   good, so the tool must always use that one and not move to the next when it is taken. With Vite
   that is `--port 5200 --strictPort`. Others take `--port`, or `PORT=5200` in front.
3. **Add it.** `--in` is the folder the command runs in, and is this folder if you leave it out.

   ```sh
   moorings add my-tool 5200 --in ~/Projects/my-tool --run "pnpm dev --port 5200 --strictPort"
   ```

   Leave out `--run` for something that is started elsewhere and only needs a name.
4. **Start it.** `moorings start my-tool` comes back once the tool answers on its port. If it
   doesn't, the error has the end of its log.
5. **See that it works**, and give the person the address:

   ```sh
   curl -sS -o /dev/null -w '%{http_code}\n' https://my-tool.localhost
   ```

For a tool that runs already, `moorings found --json` lists what has no name yet, with a suggested
name and command. If it runs in a terminal, let that end before `moorings start`: two can't have
one port.

## Change it later

```sh
moorings change my-tool --run "node server.js"   # also --in, --port, --name, --login
moorings restart my-tool                         # after a change to its code or settings
moorings log my-tool --lines 100
moorings stop my-tool
```

`change` restarts a running tool by itself when its command, folder or name changed.

## Leave to the person

- `--login on` makes a tool start at every login, and start again when it fails. Only when asked.
- `moorings remove` and `moorings uninstall`: only when asked. Removing stops the tool too.
- Tools you didn't add: look, and don't change or stop them without asking.

## Good to know

- The names work on this Mac only. Nothing can be opened from another device.
- Browsers, `curl` and Swift trust the certificates. Node needs `node --use-system-ca`. Python and
  others with a list of their own need this file as an extra authority:
  `~/Library/Application Support/Moorings/authority.pem`
- 502 from a name means the tool isn't answering on its port. 404 means no tool has that name.
- A dev server that refuses the name needs it on its list of allowed hosts. Vite allows
  `.localhost` by itself.
