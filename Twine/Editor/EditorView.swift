import SwiftUI
import MotionModel
import MotionEditing
import MotionEvaluation
import Theme

/// One project window: the canvas full-bleed underneath, and everything else
/// floating over it. Hiding a panel hands its space back to the canvas rather
/// than reflowing columns.
struct EditorView: View {
    let document: ProjectDocument
    let store: ProjectStore
    @Bindable var editor: EditorModel
    let controller: EditorController

    @Environment(MenuHost.self) private var menus


    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                TabBar()
                // The export screen covers the project, not the tabs.
                ZStack {
                    workspace
                    if editor.showExport {
                        ExportPanel(title: document.name, session: editor.exports, controller: controller, editor: editor,
                                    hasSound: !audioClips(store.project).isEmpty)
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    }
                }
            }

            if editor.showShortcuts {
                ShortcutsCard { editor.showShortcuts = false }
                    .transition(.opacity)
            }

            if let search = editor.search {
                SearchCard(source: search) { [editor] in
                    editor.search = nil
                    MainWindow.window.makeFirstResponder(MainWindow.window.preferredResponder)
                }
                .transition(.opacity)
            }

            MenuLayer()

            if OnboardingState.shared.isShowing {
                OnboardingView()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: OnboardingState.shared.isShowing)
        .animation(.easeOut(duration: 0.18), value: editor.showLayers)
        .animation(.easeOut(duration: 0.18), value: editor.showInspector)
        .animation(.easeOut(duration: 0.18), value: editor.mode)
        .animation(.easeOut(duration: 0.15), value: editor.showShortcuts)
        .animation(.easeOut(duration: 0.12), value: editor.search != nil)
        .animation(.easeOut(duration: 0.18), value: editor.notice)
        .animation(Theme.exportFade, value: editor.showExport)
        .animation(.easeOut(duration: 0.18), value: editor.exports.isExporting || editor.exports.finished != nil)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        // Every number field in the window, its cards and menus included,
        // undoes a drag as one step.
        .environment(\.scrubbing, controller.scrubbing)
        // The scene's length changes from many places (the ruler, the
        // inspector, an undo, an AI app), so the playhead is brought back
        // inside it from here.
        .onChange(of: store.project.composition.duration) { _, _ in controller.keepPlayheadInScene() }
        .environment(\.documentColors, DocumentColors { [weak controller] in controller?.project.documentColors() ?? [] })
    }

    /// The canvas, the panels and the bottom surface, under the tab bar,
    /// with the notes that show over them.
    ///
    /// One flush surface (8 December 2026): the panels meet the canvas and
    /// each other edge to edge, parted by hairlines, where they used to
    /// float over a full-window canvas as rounded cards with gaps. Hiding a
    /// panel hands its space to the canvas. In Animate the timeline runs
    /// the window's width under all three.
    private var workspace: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if editor.showLayers {
                    LayersPanel(document: document, store: store, editor: editor, controller: controller)
                        .frame(width: Theme.panelWidth)
                        .frame(maxHeight: .infinity)
                        .flushPanel(edge: .trailing)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                canvasArea
                if editor.showInspector {
                    InspectorPanel(store: store, editor: editor, controller: controller)
                        .frame(width: Theme.panelWidth)
                        .frame(maxHeight: .infinity)
                        .flushPanel(edge: .leading)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            if editor.mode == .animate {
                TimelinePanel(controller: controller, editor: editor)
                    .frame(height: editor.timelineHeight)
                    .frame(maxWidth: .infinity)
                    .flushPanel(edge: .top)
                    .overlay(alignment: .top) { timelineGrip }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    /// The canvas in the space between the panels, with what floats over
    /// it: Design's tools along its foot, and notes along its top.
    private var canvasArea: some View {
        ZStack(alignment: .bottom) {
            Theme.canvas.grained()
            CanvasView(controller: controller, editor: editor, insets: canvasInsets)

            if editor.mode == .design {
                ToolBar(editor: editor)
                    .padding(.bottom, Theme.floatInset)
                    .transition(.opacity)
            }

            if (editor.exports.isExporting || editor.exports.finished != nil) && !editor.showExport {
                ExportStatus(session: editor.exports)
                    .padding(Theme.floatInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
            }

            if let notice = editor.notice {
                NoticeCard(notice: notice, dismiss: { editor.dismissNotice() }, hold: { editor.holdNotice($0) })
                    .padding(Theme.floatInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
            }
        }
        // Nothing of the canvas shows past its own space, under a panel.
        .clipped()
    }

    /// The timeline's top edge, dragged to make it taller or shorter.
    private var timelineGrip: some View {
        Color.clear
            .frame(height: Theme.resizeEdge)
            .contentShape(Rectangle())
            .background(CursorArea(cursor: Cursors.resizeVertical))
            // SwiftUI's own pointer as well, since the window's SwiftUI puts
            // its arrow back over a cursor rect as the pointer moves.
            .pointerStyle(.image(Image(nsImage: Cursors.resizeVertical.image), hotSpot: .center))
            .gesture(DragGesture(coordinateSpace: .global)
                .onChanged { g in
                    if gripStart == nil { gripStart = editor.timelineHeight }
                    let range = EditorModel.timelineHeightRange
                    editor.timelineHeight = min(max((gripStart ?? 260) - g.translation.height, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in
                    gripStart = nil
                    editor.saveTimelineHeight()
                })
            .offset(y: -3)
    }

    @State private var gripStart: CGFloat?

    /// What floats over the canvas, so a fitted composition lands in the
    /// space that is actually visible: Design's tool bar along the foot.
    /// The panels and the timeline are beside the canvas now, not over it.
    private var canvasInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: 0,
                   bottom: editor.mode == .design ? Theme.barHeight + Theme.floatInset * 2 : 0,
                   trailing: 0)
    }
}
