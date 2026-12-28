import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:my_smart_door_bell/common/router.dart';

import '../bloc/posts_bloc.dart';
import '../widgets/posts_list.dart';

class PostsScreen extends StatelessWidget {
  const PostsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go(homeRoute),
        ),
        title: const Text('Posts'),
      ),
      body: BlocProvider(
        create: (_) =>
            PostBloc(postsRepository: RepositoryProvider.of(context))
              ..add(PostsFetchEvent()),
        child: const PostsList(),
      ),
    );
  }
}
