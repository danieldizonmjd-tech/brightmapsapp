import GoogleMaps

final class CanopyTileLayer: GMSTileLayer {
    override init() {
        super.init()
        tileSize = 256
        opacity = 0.45
        zIndex = 2
    }

    func setOverlayOpacity(_ value: Float) {
        opacity = value
        clearTileCache()
    }

    override func requestTileFor(x: UInt, y: UInt, zoom: UInt, receiver: GMSTileReceiver) {
        receiver.receiveTileWith(x: x, y: y, zoom: zoom, image: kGMSTileLayerNoTile)
    }
}
