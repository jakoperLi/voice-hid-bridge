import sys

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Vte", "2.91")
from gi.repository import GLib, Gtk, Vte


def scrolled(widget):
    scroll = Gtk.ScrolledWindow()
    scroll.add(widget)
    return scroll


def main():
    window = Gtk.Window(title="DualKey Linux Input Lab")
    window.connect("destroy", Gtk.main_quit)
    window.set_decorated(False)
    screen = window.get_screen()
    window.set_default_size(screen.get_width(), screen.get_height())

    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, margin=16)
    window.add(box)
    title = Gtk.Label(
        label="DualKey 输入测试：Ctrl+Shift+U → 松开 → 4e2d → 空格 → 中",
        xalign=0,
    )
    box.pack_start(title, False, False, 0)
    notebook = Gtk.Notebook()
    box.pack_start(notebook, True, True, 0)

    editor = Gtk.TextView(monospace=True, left_margin=12, top_margin=10)
    buf = editor.get_buffer()
    gui = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, margin=8)
    gui.pack_start(scrolled(editor), True, True, 0)
    row = Gtk.Box(spacing=12)
    gui.pack_start(row, False, False, 0)
    clear = Gtk.Button(label="清空")
    clear.connect("clicked", lambda _button: (buf.set_text(""), editor.grab_focus()))
    row.pack_start(clear, False, False, 0)
    status = Gtk.Label(label="点击上方空白处开始输入。", xalign=0)
    row.pack_start(status, True, True, 0)

    def compare(buffer):
        received = buffer.get_text(*buffer.get_bounds(), True)
        if received == "中":
            status.set_text("中文准确：中（U+4E2D）")
        elif received == "Hello World 123":
            status.set_text("英文准确：两个空格都在")
        elif not received:
            status.set_text("空白")
        else:
            status.set_text(f"已收到 {len(received)} 个字符；与两个标准样本均不完全相同")

    buf.connect("changed", compare)
    notebook.append_page(gui, Gtk.Label(label="图形编辑器 · GTK 3"))

    terminal = Vte.Terminal()
    notebook.append_page(terminal, Gtk.Label(label="终端编辑器 · VTE / nano"))
    window.show_all()
    editor.grab_focus()

    # The terminal opens an empty editor directly; it does not expose a shell.
    def spawned(_terminal, _pid, error, _data):
        if error is not None:
            print(f"nano could not start: {error.message}", file=sys.stderr)

    terminal.spawn_async(
        Vte.PtyFlags.DEFAULT, "/tmp",
        ["/usr/bin/nano", "--ignorercfiles", "/tmp/dualkey-test.txt"],
        [], GLib.SpawnFlags(0), None, None, 5000, None, spawned, None,
    )
    Gtk.main()


if __name__ == "__main__":
    main()
