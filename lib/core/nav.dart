import 'package:flutter/widgets.dart';

/// 全局路由观察者：让页面知道自己是否被别的路由压住（RouteAware）。
///
/// 主要用于「音频独占」：追剧页在被详情页 / 播放页压栈期间必须彻底停掉自己的
/// 所有 VideoPlayerController，避免播放页暂停后听到外层追剧的其他剧声音。
final RouteObserver<PageRoute<dynamic>> lvguoRouteObserver =
    RouteObserver<PageRoute<dynamic>>();
