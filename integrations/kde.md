# KDE Plasma

GUI: System Settings → Keyboard → Shortcuts → **Add New → Command or Script…**
Command: `aft toggle`, then assign the **Pause** key.

Or install the bundled desktop entry and bind it:

```sh
install -Dm644 integrations/aft-toggle.desktop ~/.local/share/applications/aft-toggle.desktop
```

Then in System Settings → Keyboard → Shortcuts, find **AFT toggle** and assign **Pause**.
