import Flutter
import QuartzCore
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private static let videoDynamicRangeNotification = Notification.Name(
    "PiliPlusVideoDynamicRangeDidChange"
  )
  private var videoHeadrooms: [Int64: CGFloat] = [:]

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    application.applicationSupportsShakeToEdit = false // Disable shake to undo
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(videoDynamicRangeDidChange(_:)),
      name: Self.videoDynamicRangeNotification,
      object: nil
    )
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  @objc private func videoDynamicRangeDidChange(_ notification: Notification) {
    guard let handleValue = notification.userInfo?["handle"] as? NSNumber,
          let hdrValue = notification.userInfo?["hdr"] as? NSNumber,
          let headroomValue = notification.userInfo?["headroom"] as? NSNumber
    else {
      return
    }
    let handle = handleValue.int64Value
    let hdr = hdrValue.boolValue
    let headroom = CGFloat(headroomValue.doubleValue)

    if hdr {
      videoHeadrooms[handle] = max(headroom, 1.0)
    } else {
      videoHeadrooms.removeValue(forKey: handle)
    }
    applyVideoDynamicRange()
  }

  private func applyVideoDynamicRange() {
    let headroom = videoHeadrooms.values.max() ?? 1.0
    let dynamicRange: CALayer.DynamicRange = headroom > 1.0 ? .high : .standard
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
      for window in scene.windows {
        let layer = window.rootViewController?.view.layer
        layer?.preferredDynamicRange = dynamicRange
        layer?.contentsHeadroom = headroom
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak scene] in
        guard let screen = scene?.screen else { return }
        NSLog(
          "PiliPlus EDR: requested=%.3f current=%.3f potential=%.3f",
          Double(headroom),
          Double(screen.currentEDRHeadroom),
          Double(screen.potentialEDRHeadroom)
        )
      }
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    engineBridge.pluginRegistry
      .registrar(forPlugin: "IOSGlassSurface")?
      .register(
        IOSGlassSurfaceFactory(),
        withId: "com.piliplus.badapple/ios-glass-surface"
      )
  }
}

final class DuoFlutterViewController: FlutterViewController {
  private var visibleVideoRoute: Int?
  private var hideVideoStatusBar = false

  override var prefersStatusBarHidden: Bool {
    hideVideoStatusBar || super.prefersStatusBarHidden
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    let channel = FlutterMethodChannel(
      name: "com.piliplus.badapple/vertical-bar",
      binaryMessenger: binaryMessenger
    )
    guard #available(iOS 27.1, *) else {
      channel.setMethodCallHandler { _, reply in reply(nil) }
      return
    }

    let observer = VerticalBarObserver()
    observer.translatesAutoresizingMaskIntoConstraints = false
    observer.isUserInteractionEnabled = false
    observer.onChange = { [weak self] geometry in
      channel.invokeMethod("changed", arguments: geometry)
      self?.updateVideoStatusBar()
    }
    view.addSubview(observer)
    NSLayoutConstraint.activate([
      observer.leftAnchor.constraint(equalTo: view.leftAnchor),
      observer.rightAnchor.constraint(equalTo: view.rightAnchor),
      observer.topAnchor.constraint(equalTo: view.topAnchor),
      observer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    channel.setMethodCallHandler { [weak self, weak observer] call, reply in
      switch call.method {
      case "getGeometry":
        reply(observer?.geometry)
      case "setVideoVisible":
        if let args = call.arguments as? [Any], args.count == 2,
           let route = args[0] as? Int, let visible = args[1] as? Bool {
          self?.setVideoVisible(route, visible)
        }
        reply(nil)
      default:
        reply(FlutterMethodNotImplemented)
      }
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    updateVideoStatusBar()
  }

  private func setVideoVisible(_ route: Int, _ visible: Bool) {
    if visible {
      visibleVideoRoute = route
    } else if visibleVideoRoute == route {
      visibleVideoRoute = nil
    }
    updateVideoStatusBar()
  }

  private func updateVideoStatusBar() {
    guard #available(iOS 27.1, *) else { return }
    let edge = view.traitCollection.verticalBarEdge
    let hide = visibleVideoRoute != nil &&
      view.bounds.height >= view.bounds.width &&
      (edge == .leading || edge == .trailing)
    guard hide != hideVideoStatusBar else { return }
    hideVideoStatusBar = hide
    setNeedsStatusBarAppearanceUpdate()
  }
}

@available(iOS 27.1, *)
private final class VerticalBarObserver: UIView {
  private(set) var geometry: [Double]?
  var onChange: (([Double]?) -> Void)?

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let current = barGeometry()
    guard geometry != current else { return }
    geometry = current
    onChange?(current)
  }

  private func barGeometry() -> [Double]? {
    guard window != nil, !bounds.isEmpty else { return nil }
    let leading: Bool
    switch traitCollection.verticalBarEdge {
    case .leading: leading = true
    case .trailing: leading = false
    default: return nil
    }
    let onLeft = leading == (effectiveUserInterfaceLayoutDirection == .leftToRight)
    let width = min(bounds.width, max(64, onLeft ? safeAreaInsets.left : safeAreaInsets.right))
    let lane = CGRect(
      x: onLeft ? bounds.minX : bounds.maxX - width,
      y: bounds.minY,
      width: width,
      height: bounds.height
    )
    // Read both in layout so UIKit invalidates it as the status area or fold changes.
    let blocked = (reservedRegions(kind: .occlusion) + reservedRegions(kind: .division))
      .map { $0.frame.intersection(lane) }
      .filter { !$0.isEmpty }
      .sorted { $0.minY < $1.minY }
    let bottom = bounds.maxY - safeAreaInsets.bottom - 12
    var start = bounds.minY + safeAreaInsets.top + 8
    var bestTop = start
    var bestBottom = start
    for region in blocked {
      let end = min(region.minY - 4, bottom)
      if end - start > bestBottom - bestTop {
        bestTop = start
        bestBottom = end
      }
      start = max(start, region.maxY + 4)
    }
    if bottom - start >= bestBottom - bestTop {
      bestTop = start
      bestBottom = bottom
    }
    return [
      onLeft ? 1 : 0, Double(width), Double(bestTop - bounds.minY),
      Double(bounds.maxY - bestBottom),
    ]
  }
}
