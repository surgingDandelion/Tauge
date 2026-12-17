import SwiftUI
import TaugeKit

/// Warp-style command blocks drawn over the terminal: a hairline between
/// commands, and a red gutter plus a faint tint for the ones that failed.
///
/// The overlay never takes clicks; it only paints using the row geometry
/// SwiftTerm reports and the command blocks the shell integration recorded.
struct TerminalBlockOverlay: View {
    @ObservedObject var tab: TerminalTab

    var body: some View {
        GeometryReader { proxy in
            // Reading the scroll position here is what refreshes the bands while
            // the user scrolls; the blocks list refreshes them on new commands.
            let bands = bands(height: proxy.size.height, scroll: tab.terminalScrollPosition)
            ZStack(alignment: .topLeading) {
                ForEach(bands) { band in
                    if band.failed {
                        Rectangle()
                            .fill(Color.red.opacity(0.07))
                            .frame(width: proxy.size.width, height: band.height)
                            .offset(y: band.top)
                    }
                    if band.showsDivider {
                        Rectangle()
                            .fill(Color(nsColor: TerminalPalette.foreground).opacity(0.12))
                            .frame(width: proxy.size.width, height: 1)
                            .offset(y: band.top)
                    }
                    if band.failed {
                        Rectangle()
                            .fill(Theme.danger.opacity(0.85))
                            .frame(width: 2.5, height: band.height)
                            .offset(y: band.top)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func bands(height: CGFloat, scroll: Double) -> [CommandBlockBand] {
        tab.bridge.blockOverlayBands(blocks: tab.commandBlocks, viewHeight: height)
    }
}
