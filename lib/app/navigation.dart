/// Page navigation + width-class layout helpers. Leaf module.
library;

import 'package:material_ui/material_ui.dart';

/// Back/forward navigation between pages: phone system back and mouse
/// side buttons both go to the previous/next page instead of closing.
class PageNav {
  static bool Function()? onBack;
  static bool Function()? onForward;
  static final List<WidgetBuilder> _forwardRoutes = [];

  static void recordPopped(Route<dynamic> route) {
    if (route is MaterialPageRoute) {
      _forwardRoutes.add(route.builder);
      if (_forwardRoutes.length > 10) _forwardRoutes.removeAt(0);
    }
  }

  static void clearForward() => _forwardRoutes.clear();

  static Future<void> back(NavigatorState nav) async {
    if (onBack?.call() == true) return;
    await nav.maybePop();
  }

  static bool _fromForward = false;

  static void forward(NavigatorState nav) {
    if (onForward?.call() == true) return;
    if (_forwardRoutes.isEmpty) return;
    final builder = _forwardRoutes.removeLast();
    _fromForward = true;
    nav.push(MaterialPageRoute(builder: builder));
  }
}

class NavObserver extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    PageNav.recordPopped(route);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Fresh navigation invalidates the forward stack.
    if (PageNav._fromForward) {
      PageNav._fromForward = false;
    } else if (previousRoute != null) {
      PageNav.clearForward();
    }
  }
}

/// Window width classes: layout by width, never by platform.
enum WidthClass { compact, medium, expanded }

WidthClass widthClassOf(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  if (w < 600) return WidthClass.compact;
  if (w < 840) return WidthClass.medium;
  return WidthClass.expanded;
}

/// Cap content width on wide windows so lists stay readable.
Widget contentCap(Widget child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: child,
      ),
    );
