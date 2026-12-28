import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/router.dart';

class PagesListScreen extends StatelessWidget {
  const PagesListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go(homeRoute),
        ),
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            FilledButton(
              onPressed: () {
                GoRouter.of(context).go(firstPageRoute);
              },
              child: const Text('Go to $firstPageRoute'),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () {
                context.go('/pages/test');
              },
              child: const Text('Go to /pages/test'),
            ),
          ],
        ),
      ),
    );
  }
}
