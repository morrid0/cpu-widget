# CPU Widget

A macOS desktop widget that shows the 5 processes using the most CPU. It refreshes every 2 seconds. Processes with the same name show as one row.

Right-click the widget and choose **Keep on Top** to show it above every app, full screen apps included. Choose it again to put it back on the desktop.

## Install

```sh
brew install morrid0/tap/cpu-widget
brew services start cpu-widget
```

The second command starts the widget now and again each time you log in. To stop it, run `brew services stop cpu-widget`.

## Build from source

You need the Xcode command line tools. If `swiftc` is missing, run `xcode-select --install`.

```sh
git clone https://github.com/morrid0/cpu-widget
cd cpu-widget
swiftc -O CpuWidget.swift -o cpu-widget
./cpu-widget &
```

The widget has no Dock icon. To stop it, run `pkill cpu-widget`.
