/// Human-readable list of the global hotkeys, shown in the menu bar.
/// Keep this in sync with the registrations in main.swift.
struct ShortcutInfo {
    let keys: String
    let action: String
}

enum Shortcuts {
    static let all: [ShortcutInfo] = [
        ShortcutInfo(keys: "⌘⌥R", action: "今すぐ再タイル (一時停止も解除)"),
        ShortcutInfo(keys: "⌘⌥1 / 2 / 3", action: "レイアウト切替 (master-stack / bsp / grid)"),
        ShortcutInfo(keys: "⌘⌥H / L", action: "マスター列を狭く / 広く"),
        ShortcutInfo(keys: "⌘⌥G", action: "サイズと位置をランダム"),
        ShortcutInfo(keys: "⌘⌥E", action: "均等・元の順に戻す"),
        ShortcutInfo(keys: "⌘⌥J / K", action: "フォーカスを次 / 前のウィンドウへ"),
        ShortcutInfo(keys: "⌘⌥⇧J / K", action: "フォーカス窓を次 / 前と入れ替え"),
        ShortcutInfo(keys: "⌘⌥Return", action: "フォーカス窓をマスターに昇格"),
        ShortcutInfo(keys: "⌘⌥F", action: "フロート化 / 解除"),
        ShortcutInfo(keys: "⌘⌥P", action: "タイリング一時停止 / 再開"),
        ShortcutInfo(keys: "タイトルバーをドラッグ", action: "別のタイルに落として入れ替え"),
    ]
}
