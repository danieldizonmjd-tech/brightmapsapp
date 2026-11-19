import Foundation

// MARK: - MapStyle
// Custom Google Maps JSON style.
// Apply via GMSMapStyle(jsonString: MapStyle.custom)
struct MapStyle {
    static let custom: String = """
    [
      {
        "elementType": "geometry",
        "stylers": [{"color": "#F5F0E8"}]
      },
      {
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#7D6E5A"}]
      },
      {
        "elementType": "labels.text.stroke",
        "stylers": [{"color": "#F5F0E8"}]
      },
      {
        "featureType": "administrative",
        "elementType": "geometry.stroke",
        "stylers": [{"color": "#C9B99A"}]
      },
      {
        "featureType": "administrative.land_parcel",
        "elementType": "geometry.stroke",
        "stylers": [{"color": "#DCCFA8"}]
      },
      {
        "featureType": "administrative.land_parcel",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#AE9F8B"}]
      },
      {
        "featureType": "administrative.neighborhood",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#9A8A78"}]
      },
      {
        "featureType": "landscape.natural",
        "elementType": "geometry",
        "stylers": [{"color": "#EDE8DF"}]
      },
      {
        "featureType": "landscape.man_made",
        "elementType": "geometry",
        "stylers": [{"color": "#EAE4D8"}]
      },
      {
        "featureType": "poi",
        "elementType": "geometry",
        "stylers": [{"color": "#C8D8B4"}]
      },
      {
        "featureType": "poi",
        "elementType": "labels.text",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "poi",
        "elementType": "labels.icon",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "poi.business",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "poi.attraction",
        "elementType": "labels.text",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "poi.park",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#C8D8B4"}]
      },
      {
        "featureType": "poi.park",
        "elementType": "labels.text",
        "stylers": [{"visibility": "on"}]
      },
      {
        "featureType": "poi.park",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#4A6E35"}]
      },
      {
        "featureType": "poi.park",
        "elementType": "labels.icon",
        "stylers": [{"visibility": "on"}]
      },
      {
        "featureType": "poi.school",
        "elementType": "geometry",
        "stylers": [{"color": "#DDD8CC"}]
      },
      {
        "featureType": "poi.school",
        "elementType": "labels.text",
        "stylers": [{"visibility": "on"}]
      },
      {
        "featureType": "poi.medical",
        "elementType": "labels.text",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "road",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#FFFFFF"}]
      },
      {
        "featureType": "road",
        "elementType": "geometry.stroke",
        "stylers": [{"color": "#D4C8B4"}]
      },
      {
        "featureType": "road",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#9C8E7D"}]
      },
      {
        "featureType": "road.arterial",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#F0EBE0"}]
      },
      {
        "featureType": "road.arterial",
        "elementType": "geometry.stroke",
        "stylers": [{"color": "#BFB49A"}]
      },
      {
        "featureType": "road.highway",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#E8E0D0"}]
      },
      {
        "featureType": "road.highway",
        "elementType": "geometry.stroke",
        "stylers": [{"color": "#BFAD94"}]
      },
      {
        "featureType": "road.highway",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#8A7C6B"}]
      },
      {
        "featureType": "road.local",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#FAFAF6"}]
      },
      {
        "featureType": "road.local",
        "elementType": "geometry.stroke",
        "stylers": [{"color": "#D4C8B4"}]
      },
      {
        "featureType": "transit",
        "elementType": "labels",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "transit.line",
        "elementType": "geometry",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "transit.station",
        "elementType": "labels.text",
        "stylers": [{"visibility": "simplified"}]
      },
      {
        "featureType": "transit.station",
        "elementType": "labels.icon",
        "stylers": [{"visibility": "on"}]
      },
      {
        "featureType": "transit.station.airport",
        "elementType": "labels.text",
        "stylers": [{"visibility": "on"}]
      },
      {
        "featureType": "water",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#B8D4E8"}]
      },
      {
        "featureType": "water",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#5A89A8"}]
      },
      {
        "featureType": "water",
        "elementType": "labels.text.stroke",
        "stylers": [{"color": "#B8D4E8"}]
      }
    ]
    """

    static let dark: String = """
    [
      {
        "elementType": "geometry",
        "stylers": [{"color": "#101512"}]
      },
      {
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#D7DED8"}]
      },
      {
        "elementType": "labels.text.stroke",
        "stylers": [{"color": "#101512"}]
      },
      {
        "featureType": "administrative",
        "elementType": "geometry.stroke",
        "stylers": [{"color": "#3A473F"}]
      },
      {
        "featureType": "administrative.land_parcel",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#7E8B83"}]
      },
      {
        "featureType": "administrative.neighborhood",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#AAB7AF"}]
      },
      {
        "featureType": "landscape.natural",
        "elementType": "geometry",
        "stylers": [{"color": "#111A14"}]
      },
      {
        "featureType": "landscape.man_made",
        "elementType": "geometry",
        "stylers": [{"color": "#171D19"}]
      },
      {
        "featureType": "poi",
        "elementType": "geometry",
        "stylers": [{"color": "#17251B"}]
      },
      {
        "featureType": "poi",
        "elementType": "labels.text",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "poi",
        "elementType": "labels.icon",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "poi.business",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "poi.park",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#17351F"}]
      },
      {
        "featureType": "poi.park",
        "elementType": "labels.text",
        "stylers": [{"visibility": "on"}]
      },
      {
        "featureType": "poi.park",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#8FD19D"}]
      },
      {
        "featureType": "poi.park",
        "elementType": "labels.icon",
        "stylers": [{"visibility": "on"}]
      },
      {
        "featureType": "poi.school",
        "elementType": "geometry",
        "stylers": [{"color": "#202722"}]
      },
      {
        "featureType": "poi.school",
        "elementType": "labels.text",
        "stylers": [{"visibility": "on"}]
      },
      {
        "featureType": "poi.medical",
        "elementType": "labels.text",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "road",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#29312C"}]
      },
      {
        "featureType": "road",
        "elementType": "geometry.stroke",
        "stylers": [{"color": "#0B0F0D"}]
      },
      {
        "featureType": "road",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#CED6D0"}]
      },
      {
        "featureType": "road.arterial",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#333B36"}]
      },
      {
        "featureType": "road.highway",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#414438"}]
      },
      {
        "featureType": "road.highway",
        "elementType": "geometry.stroke",
        "stylers": [{"color": "#121713"}]
      },
      {
        "featureType": "road.highway",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#F3D894"}]
      },
      {
        "featureType": "road.local",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#222925"}]
      },
      {
        "featureType": "transit",
        "elementType": "labels",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "transit.line",
        "elementType": "geometry",
        "stylers": [{"visibility": "off"}]
      },
      {
        "featureType": "transit.station",
        "elementType": "labels.text",
        "stylers": [{"visibility": "simplified"}]
      },
      {
        "featureType": "transit.station",
        "elementType": "labels.icon",
        "stylers": [{"visibility": "on"}]
      },
      {
        "featureType": "water",
        "elementType": "geometry.fill",
        "stylers": [{"color": "#102C38"}]
      },
      {
        "featureType": "water",
        "elementType": "labels.text.fill",
        "stylers": [{"color": "#8BC8DD"}]
      },
      {
        "featureType": "water",
        "elementType": "labels.text.stroke",
        "stylers": [{"color": "#102C38"}]
      }
    ]
    """

    /// Base style only. The Google Maps iOS SDK exposes traffic as a native layer,
    /// but not the full Google Maps app transit/biking layers. Keep the map on
    /// Google's base rendering instead of faking those layers with cloud-style rules.
    static func with(base: String = MapStyle.custom, transit: Bool = false, biking: Bool = false) -> String {
        base
    }
}
