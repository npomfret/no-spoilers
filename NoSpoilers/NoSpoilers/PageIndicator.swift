import SwiftUI
import UIKit

/// The system page control, laid out by its owner instead of floated over a pager.
///
/// **Why not `TabView`'s own index dots.** `.page(indexDisplayMode:)` draws them as an overlay on
/// the bottom of every page, so each page's scrolling content runs underneath them: the last
/// session row and the dots were drawn on top of each other. SwiftUI has no standalone page
/// control, so this wraps `UIPageControl` — the same control those dots are — and the caller puts
/// it in its own row below the pager, where nothing can scroll under it. Tap, scrub and the
/// VoiceOver adjustable action all come from UIKit unchanged.
struct PageIndicator: UIViewRepresentable {
    let pageCount: Int
    @Binding var currentPage: Int

    func makeUIView(context: Context) -> UIPageControl {
        let control = UIPageControl()
        control.addTarget(context.coordinator, action: #selector(Coordinator.pageChanged(_:)), for: .valueChanged)
        // Keep the control's own height; let the row it sits in decide the width.
        control.setContentHuggingPriority(.required, for: .vertical)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateUIView(_ control: UIPageControl, context: Context) {
        context.coordinator.currentPage = $currentPage
        control.numberOfPages = pageCount
        control.currentPage = currentPage
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(currentPage: $currentPage)
    }

    final class Coordinator: NSObject {
        var currentPage: Binding<Int>

        init(currentPage: Binding<Int>) {
            self.currentPage = currentPage
        }

        @objc func pageChanged(_ control: UIPageControl) {
            // HIG: animate a tap to the next page, not each page passed while scrubbing.
            if control.interactionState == .discrete {
                withAnimation { currentPage.wrappedValue = control.currentPage }
            } else {
                currentPage.wrappedValue = control.currentPage
            }
        }
    }
}
