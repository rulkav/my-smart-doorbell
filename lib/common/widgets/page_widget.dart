import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../router.dart';

class PageWidget extends StatelessWidget {
  const PageWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go(pagesRoute),
        ),
      ),
      body: Center(
        child: Text(
          'Current location in navigation is ${GoRouterState.of(context).uri}',
        ),
      ),
    );
  }
}
