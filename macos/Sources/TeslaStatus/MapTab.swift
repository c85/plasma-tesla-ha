import AppKit
import MapKit
import SwiftUI

struct MapTab: View {
    @Environment(Store.self) var s
    @State var position: MapCameraPosition = .automatic

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if s.lat.isNaN {
                Text("The car's location is unknown.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                Map(position: $position) {
                    Annotation(s.carName, coordinate: car) {
                        Image(systemName: "car.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.white, Color(hex: s.paintColor))
                            .shadow(radius: 2)
                    }
                    if let h = s.home, !s.atHome {
                        Marker("Home", systemImage: "house.fill", coordinate: CLLocationCoordinate2D(latitude: h.lat, longitude: h.lon))
                    }
                }
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .onAppear { recenter() }
                .onChange(of: s.lat) { _, _ in recenter() }
            }
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.locationLabel.isEmpty ? "Unknown location" : s.locationLabel).font(.headline).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { open("http://maps.apple.com/?ll=\(s.lat),\(s.lon)&q=\(urlEncode(s.carName))") } label: {
                    Label("Maps", systemImage: "map")
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(s.lat.isNaN)
                Button { open("https://www.google.com/maps?q=\(s.lat),\(s.lon)") } label: {
                    Label("Google Maps", systemImage: "globe")
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(s.lat.isNaN)
            }
        }
    }

    private var car: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: s.lat, longitude: s.lon) }
    private func recenter() {
        guard !s.lat.isNaN else { return }
        position = .region(MKCoordinateRegion(center: car, latitudinalMeters: 1200, longitudinalMeters: 1200))
    }
    private func open(_ url: String) { if let u = URL(string: url) { NSWorkspace.shared.open(u) } }

    private var detail: String {
        if s.lat.isNaN { return "" }
        var out = String(format: "%.5f, %.5f", s.lat, s.lon)
        if !s.atHome && !s.homeDistance.isNaN {
            let km = s.rangeUnit == "km"
            let d = s.homeDistance / (km ? 1000 : 1609.34)
            out += " · " + (d < 10 ? String(format: "%.1f", d) : "\(Int(d.rounded()))") + (km ? " km" : " mi") + " from home"
        }
        return out
    }
}
