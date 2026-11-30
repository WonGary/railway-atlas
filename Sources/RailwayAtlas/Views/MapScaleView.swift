import MapKit
import RailwayCore
import SwiftUI

/// Shared renderer-independent scale, with its own reserved corner.
struct MapScaleView: View {
    @Environment(\.atlasUIScale) private var uiScale
    @EnvironmentObject private var store: RailwayMapStore
    let width: Double
    let height: Double
    private var bar: (metres: Int, width: Double)? {
        let region = store.region
        guard region.usableForRailMap, width.isFinite, width > 0, height.isFinite, height > 0 else { return nil }
        let units = store.mapMode == .apple
            ? MKMapRect.world.width * region.span.longitudeDelta / 360 / width
            : RailProjection(region: region, size: CGSize(width: width, height: height)).units
        return RailDisplayPolicy.scaleBar(metresPerPoint: units * MKMetersPerMapPointAtLatitude(region.center.latitude),
                                          maximumWidth: 100 * uiScale)
    }
    var body: some View {
        if let bar {
            VStack(alignment: .leading, spacing: 3 * uiScale) {
                Text(bar.metres >= 1000 ? "\(bar.metres / 1000) km" : "\(bar.metres) m")
                    .atlasFont(.caption2.monospacedDigit())
                Path { path in
                    path.move(to: .zero); path.addLine(to: CGPoint(x: 0, y: 5 * uiScale))
                    path.addLine(to: CGPoint(x: bar.width, y: 5 * uiScale)); path.addLine(to: CGPoint(x: bar.width, y: 0))
                }.stroke(.primary.opacity(0.8), lineWidth: 1.5).frame(width: bar.width, height: 6 * uiScale)
            }
            .atlasPadding(8)
            .atlasMapControl(.scale, radius: 8 * uiScale)
            .allowsHitTesting(false)
            .accessibilityLabel("比例尺 \(bar.metres) 米")
        }
    }
}
