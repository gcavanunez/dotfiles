# Rex on Linux: documented install and upgrade path

Checked against the Rex docs and **Server & CLI preview.21 on 2026-11-18**.

- `rex server install ssh://HOST` sets up a Linux machine from another one. It
  runs Rex's installer there with `--user`, which puts `rex` in `~/.local/bin`
  without sudo, then runs `rex server install` there and adds the machine to
  your hosts. `--package` installs the system package through sudo instead.[1]
- On Linux, `rex server install` enables `rex.socket` and turns on lingering,
  so the server starts at boot, keeps running while you are logged out, and
  comes back on the next connection after `rex server stop`.[1]
- SSH is the recommended way to reach a server. Only sshd listens on the
  network, and Rex identifies you by your SSH login.[2]
- To upgrade an install-script install, run the same command again with the
  same `--channel`.[3] With `--user`, the installer replaces `~/.local/bin/rex`
  and runs `rex server install` again. It never restarts a running server.[4]
- A personal server keeps running the old version until it stops. `rex version`
  shows the installed version and `rex server status` the running one.[5]
- `rex server stop --if-idle` stops the server only if it has no sessions and
  no other connected client, and otherwise exits with status 1. Without
  `--if-idle`, stopping ends every program in the server's sessions.[6]
- Keep one copy of Rex on a machine. To move from the package to a binary
  install, remove the package first.[7]
- There is no stable release yet, so the installer falls back to `preview`.
  `snapshot` gets frequent, likely unstable builds.[8] The fleet follows
  `snapshot` since 2026-11-23. A `--user` install replaces the binary from
  whichever channel it is given, so moving from `preview` to `snapshot` was the
  same upgrade with `--channel snapshot`.
- Rex has no `rex upgrade` or `rex update` command (`rex --help`,
  `rex server --help`).

`scripts/upgrade-rex` follows these steps: run the installer again, compare
the two versions, then `rex server stop --if-idle`, or `rex server stop` with
`--force`.

[1]: https://www.superlogical.com/rex/docs/reference/cli#rex-server-install-flags-sshuserhostport----server-flag
[2]: https://www.superlogical.com/rex/docs/linux/remote-access#ssh
[3]: https://www.superlogical.com/rex/docs/linux/upgrading#upgrading-the-package
[4]: https://pkgs.superlogical.com/rex/install.sh
[5]: https://www.superlogical.com/rex/docs/linux/upgrading#what-restarts
[6]: https://www.superlogical.com/rex/docs/reference/cli#rex-server-stop
[7]: https://www.superlogical.com/rex/docs/linux/upgrading#changing-how-rex-is-installed
[8]: https://www.superlogical.com/rex/docs/linux/installation#channels
