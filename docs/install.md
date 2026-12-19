# Installing Devtop

## With Homebrew

```sh
brew tap islandboymv/tap
brew trust islandboymv/tap        # newer Homebrew asks you to trust third-party taps once
brew install --cask devtop
```

This also puts the `devtop` command-line tool on your PATH. You still need the one-time **Open Anyway** step below.

## From the disk image

1. Download **Devtop-x.y.z.dmg** from the [latest release](https://github.com/islandboymv/devtop/releases/latest).
2. Open it and drag **Devtop** onto **Applications**.
3. Open Devtop from Applications.

## "Devtop can't be opened" the first time

Devtop isn't notarised by Apple yet (that needs a paid Apple Developer ID). So the first time you open it, macOS stops it. To allow it once:

1. When macOS says it can't verify Devtop, click **Done** (not Move to Trash).
2. Open **System Settings › Privacy & Security**.
3. Scroll down to the message about Devtop and click **Open Anyway**, then confirm with your password or Touch ID.

After that it opens normally.

Prefer the terminal? This does the same:

```sh
xattr -dr com.apple.quarantine /Applications/Devtop.app
```

If you'd rather not run an unsigned app, [build it from source](../README.md#build-from-source). It takes about a minute.

## Updates

Devtop checks for a new version once a day and asks before installing it. You can also choose **Devtop › Check for Updates…**, or change this in **Settings › General**. Updates are signed with the project's key, and anything without a valid signature is refused. You only need the Privacy & Security step above for the first install.

## Checking the download

Each release lists SHA-256 checksums. To compare:

```sh
shasum -a 256 ~/Downloads/Devtop-*.dmg
```

## The command-line tool

In Devtop, open **Settings › Integrations › Copy Install Command** and paste it into Terminal. It links `devtop` into `/usr/local/bin`, which needs your password (it runs `sudo ln -sf`).

It runs your saved projects too:

```sh
devtop status            # each project and its parts; --json for scripts
devtop start shop-web    # start a project (or one part: devtop start shop-web web)
devtop stop shop-web
devtop open shop-web     # open its domain or port in the browser
devtop logs shop-web -f  # every part's output together, followed
```

Run inside a project's folder, the name can be left out. `start` and `stop` go through the Devtop app, which opens in the background if needed.

## Requirements

macOS 14 or later, on Apple silicon or Intel.

## Uninstalling

Devtop sets a few things up outside the app only when you ask. Undo them before deleting it:

1. **Local domains**, if you set them up: open **Domains › Setup › Remove Local Domains** (or run `devtop domains remove --all`). This removes the network helper, the `/etc/resolver` files, the loopback address and pf rules, and Devtop's certificate authority from your keychain.
2. **Coding agents**, if you connected any: press **Disconnect** beside each on **Agents**. That takes Devtop out of their MCP settings and removes the devtop skill it added.
3. **Database servers** you made on Services: delete the ones you no longer want there (their data goes to the Trash).
4. Quit Devtop, then `brew uninstall --cask devtop`, or move Devtop to the Trash.
5. If you installed the command-line tool: `sudo rm /usr/local/bin/devtop`.
6. Optionally delete `~/Library/Application Support/Devtop` and `~/Library/Logs/Devtop`.
