import 'package:material_ui/material_ui.dart';

sealed class FlexiyoViewState<T> {
  const FlexiyoViewState();
}

final class FlexiyoInitial<T> extends FlexiyoViewState<T> {
  const FlexiyoInitial();
}

final class FlexiyoLoading<T> extends FlexiyoViewState<T> {
  const FlexiyoLoading();
}

final class FlexiyoRefreshing<T> extends FlexiyoViewState<T> {
  const FlexiyoRefreshing({this.data});
  final T? data;
}

final class FlexiyoReady<T> extends FlexiyoViewState<T> {
  const FlexiyoReady(this.data);
  final T data;
}

final class FlexiyoEmpty<T> extends FlexiyoViewState<T> {
  const FlexiyoEmpty();
}

final class FlexiyoFailure<T> extends FlexiyoViewState<T> {
  const FlexiyoFailure(this.error, {this.cachedData});
  final Object error;
  final T? cachedData;
}

mixin ViewStateMixin<W extends StatefulWidget, T> on State<W> {
  FlexiyoViewState<T> viewState = FlexiyoInitial<T>();
  T? _lastData;
  bool _inFlight = false;

  Future<void> runViewAction(
    Future<T> Function() action, {
    bool keepData = true,
    bool isRefresh = false,
  }) async {
    if (_inFlight) return;
    _inFlight = true;
    setState(() {
      viewState = isRefresh
          ? FlexiyoRefreshing<T>(data: keepData ? _lastData : null)
          : FlexiyoLoading<T>();
    });
    try {
      final value = await action();
      if (!mounted) return;
      _lastData = value;
      setState(() {
        viewState = value is Iterable && value.isEmpty
            ? FlexiyoEmpty<T>()
            : FlexiyoReady<T>(value);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        viewState = FlexiyoFailure<T>(
          e,
          cachedData: keepData ? _lastData : null,
        );
      });
    } finally {
      _inFlight = false;
    }
  }
}
