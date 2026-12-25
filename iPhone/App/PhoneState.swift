import SwiftUI

@MainActor
final class PhoneState: ObservableObject {
    enum Tab: Hashable { case map, journal, places, library, year }
    struct Sheet: Identifiable {
        enum Content {
            case search, visit(Visit?, GeoPlace?, UUID?), detail(Visit), journey(Journey?)
        }
        let id = UUID()
        let content: Content
    }

    @Published var contents=false
    @Published var journalMode=0
    @Published var tab: Tab = .map {
        didSet {
            contents=false
            if oldValue == .map && tab != .map {
                routeID = nil
                mapRequest = nil
            }
        }
    }
    @Published var sheet: Sheet?
    @Published var selected: GeoPlace?
    @Published var mapRequest: AtlasMapRequest?
    @Published var routeID: String?
    @Published var openJourneyID: UUID?

    func search() { sheet = Sheet(content: .search) }
    func record(_ place: GeoPlace?, journeyID: UUID? = nil) { sheet = Sheet(content: .visit(nil, place, journeyID)) }
    func edit(_ visit: Visit) { sheet = Sheet(content: .visit(visit, nil, visit.journeyID)) }
    func editJourney(_ journey: Journey?) { sheet = Sheet(content: .journey(journey)) }
    func showVisit(_ visit: Visit) { sheet = Sheet(content: .detail(visit)) }

    func showPlace(_ place: GeoPlace) {
        let action: AtlasMapRequest.Action = place.id == place.regionID ? .focus(place.regionID) :
            .locate(AtlasRouteStop(name: place.name, latitude: place.coordinate.latitude, longitude: place.coordinate.longitude))
        presentOnMap(place, action: action)
    }

    private func presentOnMap(_ place: GeoPlace, action: AtlasMapRequest.Action) {
        sheet = nil
        selected = place
        tab = .map
        routeID = nil
        mapRequest = AtlasMapRequest(action: action)
    }

    func locate(_ visit: Visit) {
        let point = GeoPoint(longitude: visit.longitude, latitude: visit.latitude)
        let place = GeoPlace(id: visit.cityID ?? (visit.city.isEmpty ? visit.regionID : visit.id.uuidString), name: visit.placeName, englishName: "", countryID: visit.countryID,
                             countryName: visit.countryName, regionID: visit.regionID, cityName: visit.city.isEmpty ? nil : visit.city,
                             coordinate: point, continent: "", subdivision: nil)
        presentOnMap(place, action: .locate(AtlasRouteStop(name: visit.placeName, latitude: visit.latitude, longitude: visit.longitude)))
    }

    func openJourney(_ journey: Journey) {
        sheet = nil
        tab = .journal
        openJourneyID = journey.id
    }

    func replay(_ journey: Journey) {
        sheet = nil
        tab = .map
        selected = nil
        routeID = journey.id.uuidString
        mapRequest = AtlasMapRequest(action: .playRoute(journey.id.uuidString))
    }

    func closeReplay() {
        routeID = nil
        mapRequest = AtlasMapRequest(action: .stop)
    }
}
