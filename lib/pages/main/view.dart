import 'dart:async';
import 'dart:io';
import 'dart:math' show max;

import 'package:PiliPlus/common/assets.dart';
import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/floating_navigation_bar.dart';
import 'package:PiliPlus/common/widgets/flutter/pop_scope.dart';
import 'package:PiliPlus/common/widgets/flutter/tabs.dart';
import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/common/widgets/ios_glass_surface.dart';
import 'package:PiliPlus/common/widgets/route_aware_mixin.dart';
import 'package:PiliPlus/models/common/nav_bar_config.dart';
import 'package:PiliPlus/pages/home/view.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/utils/android/android_helper.dart';
import 'package:PiliPlus/utils/app_scheme.dart';
import 'package:PiliPlus/utils/extension/context_ext.dart';
import 'package:PiliPlus/utils/extension/size_ext.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:PiliPlus/utils/ios_duo_layout.dart';
import 'package:PiliPlus/utils/mobile_observer.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:win32/win32.dart' as kernel32;
import 'package:window_manager/window_manager.dart';

class MainApp extends StatefulWidget {
  const MainApp({super.key});

  @override
  State<MainApp> createState() => _MainAppState();
}

class _MainAppState extends PopScopeState<MainApp>
    with
        RouteAware,
        RouteAwareMixin,
        WidgetsBindingObserver,
        WindowListener,
        TrayListener {
  final _mainController = Get.put(MainController());
  late final _setting = GStorage.setting;
  late EdgeInsets _padding;
  late ThemeData theme;
  Brightness? _brightness;

  @override
  bool get initCanPop => false;

  @override
  void initState() {
    super.initState();
    addObserverMobile(this);
    if (PlatformUtils.isDesktop) {
      windowManager
        ..addListener(this)
        ..setPreventClose(true);
      if (_mainController.showTrayIcon) {
        trayManager.addListener(this);
        _handleTray();
      }
    } else {
      // FlutterSmartDialog throws
      PiliScheme.init();
    }
    if (Platform.isIOS) {
      IOSDuoLayout.verticalBar.addListener(_onVerticalBarChanged);
      unawaited(IOSDuoLayout.observe());
    }
  }

  void _onVerticalBarChanged() => setState(() {});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _padding = MediaQuery.viewPaddingOf(context);
    theme = Theme.of(context);
    final brightness = theme.brightness;
    NetworkImgLayer.reduce =
        NetworkImgLayer.reduceLuxColor != null && brightness.isDark;
    if (PlatformUtils.isDesktop) {
      if (_brightness != brightness) {
        _brightness = brightness;
        windowManager.setBrightness(brightness);
      }
    }
  }

  @override
  void didPopNext() {
    addObserverMobile(this);
    _mainController
      ..checkUnreadDynamic()
      ..checkDefaultSearch(true)
      ..checkUnread(_mainController.useBottomNav);
    super.didPopNext();
  }

  @override
  void didPushNext() {
    removeObserverMobile(this);
    super.didPushNext();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _mainController
        ..checkUnreadDynamic()
        ..checkDefaultSearch(true)
        ..checkUnread(_mainController.useBottomNav);
    }
  }

  @override
  void dispose() {
    if (Platform.isIOS) {
      IOSDuoLayout.verticalBar.removeListener(_onVerticalBarChanged);
    }
    if (PlatformUtils.isDesktop) {
      trayManager.removeListener(this);
      windowManager.removeListener(this);
    }
    removeObserverMobile(this);
    PiliScheme.listener?.cancel();
    GStorage.close();
    super.dispose();
  }

  @override
  void onWindowMaximize() {
    _setting.put(SettingBoxKey.isWindowMaximized, true);
  }

  @override
  void onWindowUnmaximize() {
    _setting.put(SettingBoxKey.isWindowMaximized, false);
  }

  @override
  Future<void> onWindowMoved() async {
    if (PlPlayerController.instance?.isDesktopPip ?? false) {
      return;
    }
    final Offset offset = await windowManager.getPosition();
    _setting.put(SettingBoxKey.windowPosition, [offset.dx, offset.dy]);
  }

  @override
  Future<void> onWindowResized() async {
    if (PlPlayerController.instance?.isDesktopPip ?? false) {
      return;
    }
    final Rect bounds = await windowManager.getBounds();
    _setting.putAll({
      SettingBoxKey.windowSize: [bounds.width, bounds.height],
      SettingBoxKey.windowPosition: [bounds.left, bounds.top],
    });
  }

  @override
  void onWindowClose() {
    if (_mainController.showTrayIcon && _mainController.minimizeOnExit) {
      windowManager.hide();
      _onHideWindow();
    } else {
      _onClose();
    }
  }

  Future<void> _onClose() async {
    await GStorage.compact();
    await GStorage.close();
    await trayManager.destroy();
    if (Platform.isWindows) {
      // flutter_inappwebview
      // 6.2.0-beta.2+ https://github.com/pichillilorenzo/flutter_inappwebview/issues/2482
      // 6.1.5 https://github.com/pichillilorenzo/flutter_inappwebview/issues/2512#issuecomment-3031039587
      final hProcess = kernel32.GetCurrentProcess();
      kernel32.TerminateProcess(hProcess, 0);
    } else {
      exit(0);
    }
  }

  @override
  void onWindowMinimize() {
    _onHideWindow();
  }

  @override
  void onWindowRestore() {
    _onShowWindow();
  }

  void _onHideWindow() {
    if (_mainController.pauseOnMinimize) {
      if (PlPlayerController.instance case final player?) {
        if (_mainController.isPlaying = player.playerStatus.isPlaying) {
          player.pause();
        }
      } else {
        _mainController.isPlaying = false;
      }
    }
  }

  void _onShowWindow() {
    if (_mainController.pauseOnMinimize && _mainController.isPlaying) {
      PlPlayerController.instance?.play();
    }
  }

  @override
  Future<void> onTrayIconMouseDown() async {
    if (await windowManager.isVisible()) {
      _onHideWindow();
      windowManager.hide();
    } else {
      _onShowWindow();
      windowManager.show();
    }
  }

  @override
  Future<void> onTrayIconRightMouseDown() async {
    // ignore: deprecated_member_use
    trayManager.popUpContextMenu(bringAppToFront: true);
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'show':
        windowManager.show();
      case 'exit':
        _onClose();
    }
  }

  Future<void> _handleTray() async {
    if (Platform.isWindows) {
      await trayManager.setIcon(Assets.logoIco);
    } else {
      await trayManager.setIcon(Assets.logoLarge);
    }
    if (!Platform.isLinux) {
      await trayManager.setToolTip(Constants.appName);
    }

    Menu trayMenu = Menu(
      items: [
        MenuItem(key: 'show', label: '显示窗口'),
        MenuItem.separator(),
        MenuItem(key: 'exit', label: '退出 ${Constants.appName}'),
      ],
    );
    await trayManager.setContextMenu(trayMenu);
  }

  @pragma('vm:prefer-inline')
  static void _onBack() {
    if (Platform.isAndroid) {
      PiliAndroidHelper.back();
    }
  }

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (_mainController.directExitOnBack) {
      _onBack();
    } else {
      if (_mainController.selectedIndex.value != 0) {
        _mainController
          ..setIndex(0)
          ..barOffset?.value = 0.0
          ..showBottomBar?.value = true
          ..setSearchBar();
      } else {
        _onBack();
      }
    }
  }

  Widget? get _bottomNav {
    Widget? bottomNav;
    if (_mainController.navigationBars.length > 1) {
      if (IOSGlassSurface.isSupported || _mainController.floatingNavBar) {
        bottomNav = Obx(
          () => FloatingNavigationBar(
            onDestinationSelected: _mainController.setIndex,
            selectedIndex: _mainController.selectedIndex.value,
            destinations: _mainController.navigationBars
                .map(
                  (e) => FloatingNavigationDestination(
                    label: e.label,
                    icon: _buildIcon(type: e),
                    selectedIcon: _buildIcon(type: e, selected: true),
                  ),
                )
                .toList(),
          ),
        );
      } else if (_mainController.enableMYBar) {
        bottomNav = Obx(
          () => NavigationBar(
            maintainBottomViewPadding: true,
            onDestinationSelected: _mainController.setIndex,
            selectedIndex: _mainController.selectedIndex.value,
            destinations: _mainController.navigationBars
                .map(
                  (e) => NavigationDestination(
                    label: e.label,
                    icon: _buildIcon(type: e),
                    selectedIcon: _buildIcon(type: e, selected: true),
                  ),
                )
                .toList(),
          ),
        );
      } else {
        bottomNav = Obx(
          () => BottomNavigationBar(
            currentIndex: _mainController.selectedIndex.value,
            onTap: _mainController.setIndex,
            iconSize: 16,
            selectedFontSize: 12,
            unselectedFontSize: 12,
            type: .fixed,
            items: _mainController.navigationBars
                .map(
                  (e) => BottomNavigationBarItem(
                    label: e.label,
                    icon: _buildIcon(type: e),
                    activeIcon: _buildIcon(type: e, selected: true),
                  ),
                )
                .toList(),
          ),
        );
      }

      if (IOSGlassSurface.isSupported) {
        final glassTheme = theme.copyWith(
          bottomNavigationBarTheme: theme.bottomNavigationBarTheme.copyWith(
            backgroundColor: Colors.transparent,
            elevation: 0,
          ),
          navigationBarTheme: theme.navigationBarTheme.copyWith(
            backgroundColor: Colors.transparent,
            elevation: 0,
            surfaceTintColor: Colors.transparent,
          ),
        );
        bottomNav = Theme(data: glassTheme, child: bottomNav);
      }

      if (_mainController.hideBottomBar) {
        if (_mainController.barOffset case final barOffset?) {
          return Obx(
            () => FractionalTranslation(
              translation: Offset(
                0.0,
                barOffset.value / Style.topBarHeight,
              ),
              child: bottomNav,
            ),
          );
        }
        if (_mainController.showBottomBar case final showBottomBar?) {
          return Obx(
            () => AnimatedSlide(
              curve: Curves.easeInOutCubicEmphasized,
              duration: const Duration(milliseconds: 500),
              offset: Offset(0, showBottomBar.value ? 0 : 1),
              child: bottomNav,
            ),
          );
        }
      }
    }

    return bottomNav;
  }

  Widget _sideBar(ThemeData theme) {
    return _mainController.navigationBars.length > 1
        ? context.isTablet && _mainController.optTabletNav
              ? IOSGlassSurface.isSupported
                    ? _iosTabletSideDock(theme)
                    : Column(
                        children: [
                          const SizedBox(height: 25),
                          userAndSearchVertical(theme),
                          const Spacer(flex: 2),
                          Expanded(
                            flex: 5,
                            child: SizedBox(
                              width: 130,
                              child: Obx(
                                () => NavigationDrawer(
                                  backgroundColor: Colors.transparent,
                                  tilePadding: const .symmetric(
                                    vertical: 5,
                                    horizontal: 12,
                                  ),
                                  indicatorShape: const RoundedRectangleBorder(
                                    borderRadius: .all(.circular(16)),
                                  ),
                                  onDestinationSelected:
                                      _mainController.setIndex,
                                  selectedIndex:
                                      _mainController.selectedIndex.value,
                                  children: _mainController.navigationBars
                                      .map(
                                        (e) => NavigationDrawerDestination(
                                          label: Text(e.label),
                                          icon: _buildIcon(type: e),
                                          selectedIcon: _buildIcon(
                                            type: e,
                                            selected: true,
                                          ),
                                        ),
                                      )
                                      .toList(),
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
              : Obx(
                  () => NavigationRail(
                    groupAlignment: 0.5,
                    selectedIndex: _mainController.selectedIndex.value,
                    onDestinationSelected: _mainController.setIndex,
                    labelType: .selected,
                    leading: userAndSearchVertical(theme),
                    destinations: _mainController.navigationBars
                        .map(
                          (e) => NavigationRailDestination(
                            label: Text(e.label),
                            icon: _buildIcon(type: e),
                            selectedIcon: _buildIcon(type: e, selected: true),
                          ),
                        )
                        .toList(),
                  ),
                )
        : Container(
            width: 80,
            padding: const .only(top: 10),
            child: userAndSearchVertical(theme),
          );
  }

  Widget _iosTabletSideDock(ThemeData theme) {
    final navigationHeight =
        _mainController.navigationBars.length * 72.0 + 16.0;
    final railTheme = theme.copyWith(
      navigationRailTheme: theme.navigationRailTheme.copyWith(
        backgroundColor: Colors.transparent,
        elevation: 0,
        minWidth: 68,
        useIndicator: true,
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      child: Align(
        alignment: Alignment.center,
        child: IOSGlassSurface(
          borderRadius: 28,
          tintColor: const Color(0x18000000),
          child: Theme(
            data: railTheme,
            child: SizedBox(
              width: 76,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 12),
                  userAndSearchVertical(theme),
                  Divider(
                    height: 17,
                    indent: 14,
                    endIndent: 14,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.45,
                    ),
                  ),
                  SizedBox(
                    height: navigationHeight,
                    child: Obx(
                      () => NavigationRail(
                        backgroundColor: Colors.transparent,
                        groupAlignment: 0,
                        minWidth: 68,
                        labelType: NavigationRailLabelType.none,
                        selectedIndex: _mainController.selectedIndex.value,
                        onDestinationSelected: _mainController.setIndex,
                        destinations: _mainController.navigationBars
                            .map(
                              (e) => NavigationRailDestination(
                                label: Text(e.label),
                                icon: _buildIcon(type: e),
                                selectedIcon: _buildIcon(
                                  type: e,
                                  selected: true,
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _verticalDock({required bool showSearch}) {
    final colors = theme.colorScheme;
    return Align(
      alignment: Alignment.bottomCenter,
      child: SizedBox(
        width: 70,
        child: IOSGlassSurface(
          borderRadius: 25,
          tintColor: const Color(0x28000000),
          child: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Obx(() {
                final selectedIndex = _mainController.selectedIndex.value;
                final destinations = _mainController.navigationBars;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showSearch)
                      IconButton(
                        tooltip: '搜索',
                        icon: const Icon(Icons.search_outlined),
                        onPressed: () => Get.toNamed('/search'),
                      ),
                    for (var index = 0; index < destinations.length; index++)
                      Semantics(
                        button: true,
                        selected: index == selectedIndex,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => _mainController.setIndex(index),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 76),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Container(
                                    width: 54,
                                    height: 32,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: index == selectedIndex
                                          ? colors.secondaryContainer
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: IconTheme(
                                      data: IconThemeData(
                                        color: index == selectedIndex
                                            ? colors.onSecondaryContainer
                                            : colors.onSurfaceVariant,
                                      ),
                                      child: _buildIcon(
                                        type: destinations[index],
                                        selected: index == selectedIndex,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    destinations[index].label,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.labelMedium,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              }),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final verticalBar = IOSDuoLayout.verticalBar.value;
    final bar =
        verticalBar != null &&
            size.height - verticalBar.top - verticalBar.bottom >= 50
        ? verticalBar
        : null;
    final useBottomNav = _mainController.useBottomNav =
        bar == null &&
        !_mainController.useSideBar &&
        size.isPortrait &&
        !(Platform.isIOS && context.isTablet);
    Widget child;
    if (_mainController.mainTabBarView) {
      child = CustomTabBarView(
        scrollDirection: _mainController.useBottomNav ? .horizontal : .vertical,
        physics: const NeverScrollableScrollPhysics(),
        controller: _mainController.controller,
        children: _mainController.navigationBars.map((i) => i.page).toList(),
      );
    } else {
      child = PageView(
        physics: const NeverScrollableScrollPhysics(),
        controller: _mainController.controller,
        children: _mainController.navigationBars.map((i) => i.page).toList(),
      );
    }

    final bottomNav = useBottomNav ? _bottomNav : null;
    child = Row(
      children: [
        if (!useBottomNav && bar == null) ...[
          _sideBar(theme),
          if (!(IOSGlassSurface.isSupported && context.isTablet))
            VerticalDivider(
              width: 1,
              endIndent: _padding.bottom,
              color: theme.colorScheme.outline.withValues(alpha: 0.06),
            ),
        ],
        Expanded(key: const ValueKey('main-pages'), child: child),
      ],
    );

    child = Scaffold(
      extendBody: true,
      resizeToAvoidBottomInset: false,
      backgroundColor: IOSGlassSurface.isSupported ? Colors.transparent : null,
      appBar: AppBar(
        toolbarHeight: 0,
        backgroundColor: IOSGlassSurface.isSupported
            ? Colors.transparent
            : null,
      ),
      body: Padding(
        padding: EdgeInsets.only(
          left: max(
            Platform.isIOS || useBottomNav ? _padding.left : 0.0,
            bar != null && bar.left ? bar.width : 0.0,
          ),
          right: max(
            _padding.right,
            bar != null && !bar.left ? bar.width : 0.0,
          ),
        ),
        child: child,
      ),
      bottomNavigationBar: bottomNav,
    );
    if (Platform.isIOS) {
      child = Stack(
        children: [
          Positioned.fill(child: child),
          if (bar != null)
            Positioned(
              left: bar.left ? 4 : null,
              right: bar.left ? null : 4,
              top: bar.top,
              bottom: bar.bottom,
              width: max(0.0, bar.width - 8),
              child: ClipRect(
                child: _verticalDock(
                  showSearch: _mainController.useSideBar || !size.isPortrait,
                ),
              ),
            ),
        ],
      );
    }

    if (IOSGlassSurface.isSupported) {
      final colorScheme = theme.colorScheme;
      final glassTheme = theme.copyWith(
        scaffoldBackgroundColor: Colors.transparent,
        cardTheme: theme.cardTheme.copyWith(
          color: colorScheme.surface.withValues(alpha: 0.72),
          elevation: 0,
        ),
      );
      child = DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colorScheme.surface,
              Color.lerp(
                colorScheme.surface,
                colorScheme.primaryContainer,
                0.22,
              )!,
              Color.lerp(
                colorScheme.surface,
                colorScheme.tertiaryContainer,
                0.16,
              )!,
            ],
          ),
        ),
        child: Theme(data: glassTheme, child: child),
      );
    }

    if (PlatformUtils.isMobile) {
      child = AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: theme.brightness.reverse,
        ),
        child: child,
      );
    }

    return child;
  }

  Widget _buildIcon({required NavigationBarType type, bool selected = false}) {
    final icon = selected ? type.selectIcon : type.icon;
    return type == .dynamics
        ? Obx(
            () {
              final dynCount = _mainController.dynCount.value;
              return Badge(
                isLabelVisible: dynCount > 0,
                label: _mainController.dynamicBadgeMode == .number
                    ? Text(dynCount.toString())
                    : null,
                padding: const .symmetric(horizontal: 6),
                child: icon,
              );
            },
          )
        : icon;
  }

  Widget userAndSearchVertical(ThemeData theme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        userAvatar(theme: theme, mainController: _mainController),
        const SizedBox(height: 8),
        msgBadge(_mainController),
        IconButton(
          tooltip: '搜索',
          icon: const Icon(
            Icons.search_outlined,
            semanticLabel: '搜索',
          ),
          onPressed: () => Get.toNamed('/search'),
        ),
      ],
    );
  }
}
