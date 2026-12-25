# Notification History

An Omarchy shell bar widget for browsing past desktop notifications. Click the
bell in the bar to open a scrollable, searchable panel showing the last 24
hours of notifications from the notification daemon's persisted history.

## Features

- Click the bar icon to open or close the notification history panel.
- Scroll or use the arrow keys to move through notifications; type to filter
  by app, summary, or body text.
- Press Enter or Ctrl+C to copy a notification's text to the clipboard.
- Press Escape to clear the search, then close the panel.
- Reads `~/.local/state/omarchy/notifications/history.json` read-only and
  renders all notification content as plain text.
- Follows the active Omarchy theme and language.

## Install

```bash
omarchy plugin add https://github.com/mightbeloren/omarchy-notification-history.git --enable
```

Then place the widget on the bar if it is not there yet:

```bash
omarchy bar put loren.notification-history --section right
```

## Requirements

- Omarchy with the Omarchy shell (`omarchy-shell`).
- `wl-copy` from `wl-clipboard` for copying notification text.

## Updating

```bash
omarchy plugin update loren.notification-history
```

## Uninstall

```bash
omarchy plugin disable loren.notification-history
omarchy plugin remove loren.notification-history
```
