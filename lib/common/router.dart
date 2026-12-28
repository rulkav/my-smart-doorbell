import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/screens/screens.dart';
import 'package:my_smart_door_bell/common/widgets/widgets.dart';
import 'package:my_smart_door_bell/features/features.dart';

/* * * * * * * * * * * *
*
* /home
* /pages
*     /pages/1
*     /pages/2
*     ...
*     /pages/test
*
* * * * * * * * * * * */
const String homeRoute = '/';
const String pagesRoute = '/pages';
const String postsRoute = '/posts';
const String pagesDynamicRoute = ':id';
const String firstPageRoute = '/pages/1';
const String doorbellRoute = '/doorbell';
const String doorbellEventsRoute = '/doorbell/events';
const String doorbellSettingsRoute = '/doorbell/settings';
const String cameraRecordingSettingsRoute = '/doorbell/settings/camera';

final goRouter = GoRouter(
  initialLocation: homeRoute,
  errorBuilder: (context, state) => ErrorScreen(state.error),
  routes: [
    GoRoute(
      path: doorbellRoute,
      pageBuilder: (context, state) =>
          _TransitionPage(key: state.pageKey, child: const DoorbellScreen()),
    ),
    GoRoute(
      path: doorbellEventsRoute,
      pageBuilder: (context, state) => _TransitionPage(
        key: state.pageKey,
        child: const DoorbellEventsScreen(),
      ),
    ),
    GoRoute(
      path: doorbellSettingsRoute,
      pageBuilder: (context, state) => _TransitionPage(
        key: state.pageKey,
        child: const CameraRecordingSettingsScreen(),
      ),
    ),
    GoRoute(
      path: cameraRecordingSettingsRoute,
      pageBuilder: (context, state) => _TransitionPage(
        key: state.pageKey,
        child: const CameraRecordingDetailScreen(),
      ),
    ),
    GoRoute(
      path: homeRoute,
      pageBuilder: (context, state) =>
          _TransitionPage(key: state.pageKey, child: const HomeScreen()),
    ),
    GoRoute(
      path: postsRoute,
      pageBuilder: (context, state) =>
          _TransitionPage(key: state.pageKey, child: const PostsScreen()),
      routes: <RouteBase>[
        GoRoute(
          path: pagesDynamicRoute,
          // builder: (BuildContext context, GoRouterState state) {
          //   return const PageWidget();
          // },
          pageBuilder: (context, state) =>
              _TransitionPage(key: state.pageKey, child: const PageWidget()),
        ),
      ],
    ),
    GoRoute(
      path: pagesRoute,
      pageBuilder: (context, state) =>
          _TransitionPage(key: state.pageKey, child: const PagesListScreen()),
      routes: <RouteBase>[
        GoRoute(
          path: pagesDynamicRoute,
          // builder: (BuildContext context, GoRouterState state) {
          //   return const PageWidget();
          // },
          pageBuilder: (context, state) =>
              _TransitionPage(key: state.pageKey, child: const PageWidget()),
        ),
      ],
    ),
  ],
);

class _TransitionPage extends CustomTransitionPage {
  _TransitionPage({super.key, required super.child})
    : super(
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
        // create your own or use an existing one
        // ScaleTransition(scale: animation, child: child),
      );
}
