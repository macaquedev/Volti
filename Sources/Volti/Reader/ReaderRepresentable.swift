import SwiftUI

struct ReaderRepresentable: UIViewControllerRepresentable {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    let model: ReaderModel
    let renderer: PageRenderer
    private var linkPreference = LinkSizePreference()
    @AppStorage(SettingsKeys.contextualMenus) private var contextualMenus = true
    let options: ViewingOptions

    private var resolvedOptions: ViewingOptions {
        var result = options
        result.linkSize = linkPreference.selection
        result.contextualMenus = contextualMenus
        return result
    }

    @AppStorage(SettingsKeys.bestFitControls) private var bestFitControls = false
    @AppStorage("setting.showSingleTab") private var showSingleTab = false
    let reservesTitleBar: Bool
    private var showsTabs: Bool { app.showsTabs(showSingleTab: showSingleTab) }
    @Environment(TabsModel.self) private var tabs
    @Environment(ViewingSettings.self) private var settings

    func makeCoordinator() -> ReaderPencilInteraction {
        ReaderPencilInteraction(reader: model, shell: shell, tabs: tabs, settings: settings)
    }

    func makeUIViewController(context: Context) -> ReaderViewController {
        let controller = ReaderViewController(model: model, renderer: renderer, options: resolvedOptions)
        controller.app = app
        controller.apply(reservesTitleBar: reservesTitleBar, showsTabs: showsTabs, bestFit: bestFitControls, animated: false)
        context.coordinator.attach(to: controller.view)
        return controller
    }

    func updateUIViewController(_ controller: ReaderViewController, context: Context) {
        if case .tool(.crop) = shell.panels.panel { controller.cropHasKeyboard = true }
        else { controller.cropHasKeyboard = false }
        context.coordinator.remember(model.annotations?.tool)
        controller.panelStyle = context.environment.panelStyle
        controller.apply(options: resolvedOptions)
        let animated = context.transaction.animation != nil && !context.transaction.disablesAnimations
        controller.apply(reservesTitleBar: reservesTitleBar, showsTabs: showsTabs, bestFit: bestFitControls, animated: animated)
    }
}
