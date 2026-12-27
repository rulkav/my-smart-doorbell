import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:my_smart_door_bell/features/doorbell/history/models/doorbell_event.dart';

/// Keeps the selected event type while the history screen is open.
class HistoryFilterCubit extends Cubit<DoorbellEventType?> {
  HistoryFilterCubit() : super(null);

  void select(DoorbellEventType? type) => emit(type);
}
