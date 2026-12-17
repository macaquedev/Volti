precondition(PinnedTools.key == "setting.pinnedTools")
precondition(PinnedTools.parse("").isEmpty && PinnedTools.encode([]).isEmpty)
let original: [Tool] = [.links, .settings, .crop]
precondition(PinnedTools.parse(PinnedTools.encode(original)) == original)
precondition(PinnedTools.parse("links,,unknown,settings,links,crop") == original)
precondition(PinnedTools.encode([.links, .links, .crop]) == "links,crop")
print("PASS: pinned tool order, empty preferences, unknown IDs and duplicates")
precondition(Tool.toolbarChoices.map(\.title) == [
    "Annotate", "Links", "Buttons", "Rearrange", "Crop", "Share", "Store", "Services",
    "Scan", "Templates", "Sync", "Piano", "Record", "Perform", "Cue", "Devices", "Dashboard"
])
// Both Customise menus and the Tools panel use these symbols.
precondition(Tool.annotate.symbol == "scribble.variable")
precondition(Tool.store.symbol == "bag")
precondition(Tool.toolbarChoices.filter(\.needsScore) == [.annotate, .links, .buttons, .rearrange, .crop, .share, .perform])
print("PASS: both title bar slots share the captured choices and score requirements")
let recent = "settings,buttons,links,crop,annotate"
let crop = PinnedTools.setting(.crop, pinned: true, in: "")
let both = PinnedTools.setting(.buttons, pinned: true, in: crop)
precondition(PinnedTools.parse(both) == [.crop, .buttons])
precondition(PinnedTools.setting(.crop, pinned: true, in: both) == both)
precondition(RecentTools.parse(recent, excluding: PinnedTools.parse(both)) == [.settings, .links, .annotate])
let remaining = PinnedTools.setting(.crop, pinned: false, in: both)
precondition(RecentTools.parse(recent, excluding: PinnedTools.parse(remaining)) == [.settings, .links, .crop, .annotate])
precondition(PinnedTools.setting(.buttons, pinned: false, in: remaining).isEmpty)
print("PASS: pin in insertion order, exclude from recent tools and restore on unpin")
