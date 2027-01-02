import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/common/flexiyo_async_view.dart';
import 'package:flexiyo/widgets/common/flexiyo_filter_bar.dart';
import 'package:flexiyo/widgets/common/flexiyo_gap.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flexiyo/widgets/safety/report_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

class ReportTimelineStep {
  const ReportTimelineStep({required this.status, required this.at});

  final String status;
  final int at;

  factory ReportTimelineStep.fromJson(Map<String, dynamic> json) {
    return ReportTimelineStep(
      status: json['status']?.toString() ?? 'pending',
      at: (json['at'] as num?)?.toInt() ?? 0,
    );
  }
}

class UserReportItem {
  const UserReportItem({
    required this.id,
    required this.type,
    required this.reason,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.targetLabel,
    required this.timeline,
    this.resolvedNote,
  });

  final String id;
  final String type;
  final String reason;
  final String status;
  final int createdAt;
  final int updatedAt;
  final String targetLabel;
  final List<ReportTimelineStep> timeline;
  final String? resolvedNote;

  factory UserReportItem.fromJson(Map<String, dynamic> json) {
    final rawTimeline = json['timeline'];
    final timeline = rawTimeline is List
        ? rawTimeline
            .whereType<Map>()
            .map((e) => ReportTimelineStep.fromJson(
                  Map<String, dynamic>.from(e),
                ))
            .toList()
        : const <ReportTimelineStep>[];
    return UserReportItem(
      id: json['id']?.toString() ?? '',
      type: json['type']?.toString() ?? 'profile',
      reason: json['reason']?.toString() ?? 'other',
      status: json['status']?.toString() ?? 'pending',
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      targetLabel: json['targetLabel']?.toString() ?? 'Reported content',
      timeline: timeline,
      resolvedNote: json['resolvedNote']?.toString(),
    );
  }
}

final userReportsProvider =
    FutureProvider.autoDispose<List<UserReportItem>>((ref) async {
  final data = await ref.read(apiServiceProvider).listReports();
  final rawList = data['reports'];
  if (rawList is! List) return const [];
  return rawList
      .whereType<Map>()
      .map((e) => UserReportItem.fromJson(Map<String, dynamic>.from(e)))
      .toList();
});

enum _ReportFilter {
  all('All'),
  open('Open'),
  reviewing('Under review'),
  resolved('Resolved');

  const _ReportFilter(this.label);
  final String label;

  bool matches(UserReportItem item) {
    switch (this) {
      case _ReportFilter.all:
        return true;
      case _ReportFilter.open:
        return item.status == 'pending';
      case _ReportFilter.reviewing:
        return item.status == 'reviewing';
      case _ReportFilter.resolved:
        return item.status == 'resolved' || item.status == 'dismissed';
    }
  }
}

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  _ReportFilter _filter = _ReportFilter.all;

  @override
  Widget build(BuildContext context) {
    final asyncReports = ref.watch(userReportsProvider);

    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'My Reports',
        fallbackRoute: '/settings',
      ),
      body: FlexiyoAsyncView<List<UserReportItem>>(
        value: asyncReports,
        loading: const _ReportsSkeleton(),
        errorMessage: 'Could not load your reports.',
        onRetry: () => ref.invalidate(userReportsProvider),
        data: (reports) {
          final openCount = reports
              .where((r) => r.status == 'pending' || r.status == 'reviewing')
              .length;
          final resolvedCount = reports
              .where((r) => r.status == 'resolved' || r.status == 'dismissed')
              .length;
          final filtered = reports.where(_filter.matches).toList();

          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(userReportsProvider);
              await ref.read(userReportsProvider.future);
            },
            child: ListView(
              padding: const EdgeInsets.all(FlexiyoSpacing.s16),
              children: [
                _SummaryHeader(
                  openCount: openCount,
                  resolvedCount: resolvedCount,
                ),
                const FlexiyoGap.v(FlexiyoSpacing.s12),
                FlexiyoFilterBar<_ReportFilter>(
                  items: _ReportFilter.values,
                  selected: _filter,
                  labelBuilder: (f) => f.label,
                  onChanged: (f) => setState(() => _filter = f),
                ),
                const FlexiyoGap.v(FlexiyoSpacing.s16),
                if (filtered.isEmpty)
                  _EmptyReports(filterLabel: _filter.label)
                else
                  for (final item in filtered) ...[
                    _ReportCard(
                      item: item,
                      onTap: () => _showDetailPopup(context, item),
                    ),
                    const FlexiyoGap.v(FlexiyoSpacing.s12),
                  ],
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _showDetailPopup(
    BuildContext context,
    UserReportItem item,
  ) async {
    final cs = Theme.of(context).colorScheme;
    await showAppPopup<void>(
      context: context,
      builder: (popupCtx) => AppPopup(
        title: item.targetLabel,
        subtitle: 'Report ID: ${item.id}',
        leading: HugeIcon(
          icon: _typeIcon(item.type),
          color: cs.primary,
          size: 22,
        ),
        footer: SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: () {
              Navigator.of(popupCtx).pop();
              showReportSheet(
                context,
                ref: ref,
                targetType: _parseTargetType(item.type),
                targetId: item.id,
                targetLabel: item.targetLabel,
              );
            },
            child: const Text('Appeal / Add details'),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _StatusStepper(item: item),
            const SizedBox(height: FlexiyoSpacing.s16),
            if (item.resolvedNote != null && item.resolvedNote!.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(FlexiyoSpacing.s12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(FlexiyoRadius.md),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Resolution note',
                      style: TextStyle(
                        fontSize: FlexiyoText.sizeXs,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const FlexiyoGap.v(FlexiyoSpacing.s4),
                    Text(
                      item.resolvedNote!,
                      style: TextStyle(
                        fontSize: FlexiyoText.sizeSm,
                        color: cs.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SummaryHeader extends StatelessWidget {
  const _SummaryHeader({
    required this.openCount,
    required this.resolvedCount,
  });

  final int openCount;
  final int resolvedCount;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: _SummaryTile(
            label: 'Open',
            value: '$openCount',
            accent: cs.primary,
          ),
        ),
        const SizedBox(width: FlexiyoSpacing.s12),
        Expanded(
          child: _SummaryTile(
            label: 'Resolved',
            value: '$resolvedCount',
            accent: cs.tertiary,
          ),
        ),
      ],
    );
  }
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.label,
    required this.value,
    required this.accent,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(FlexiyoSpacing.s14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(FlexiyoRadius.lg),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: FlexiyoText.sizeXl,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: FlexiyoText.sizeXs,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.item, required this.onTap});

  final UserReportItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final created = item.createdAt > 0
        ? DateFormat('MMM d, yyyy').format(
            DateTime.fromMillisecondsSinceEpoch(item.createdAt * 1000)
                .toLocal(),
          )
        : '—';
    return Material(
      color: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FlexiyoRadius.lg),
        side: BorderSide(color: cs.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(FlexiyoRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(FlexiyoSpacing.s14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(FlexiyoRadius.md),
                ),
                alignment: Alignment.center,
                child: HugeIcon(
                  icon: _typeIcon(item.type),
                  color: cs.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: FlexiyoSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.targetLabel,
                      style: TextStyle(
                        fontSize: FlexiyoText.sizeMd,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const FlexiyoGap.v(FlexiyoSpacing.s4),
                    Wrap(
                      spacing: FlexiyoSpacing.s6,
                      runSpacing: FlexiyoSpacing.s4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: FlexiyoSpacing.s8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            borderRadius:
                                BorderRadius.circular(FlexiyoRadius.full),
                          ),
                          child: Text(
                            _reasonLabel(item.reason),
                            style: TextStyle(
                              fontSize: FlexiyoText.sizeXs,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Text(
                          created,
                          style: TextStyle(
                            fontSize: FlexiyoText.sizeXs,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: FlexiyoSpacing.s8),
              _StatusBadge(status: item.status),
              const SizedBox(width: FlexiyoSpacing.s4),
              HugeIcon(
                icon: HugeIcons.strokeRoundedArrowRight01,
                color: cs.outline,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (label, color) = switch (status) {
      'reviewing' => ('Reviewing', cs.secondary),
      'resolved' => ('Resolved', cs.tertiary),
      'dismissed' => ('Closed', cs.outline),
      _ => ('Open', cs.primary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: FlexiyoSpacing.s8,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(FlexiyoRadius.full),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: FlexiyoText.sizeXs,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _StatusStepper extends StatelessWidget {
  const _StatusStepper({required this.item});

  final UserReportItem item;

  static const _steps = [
    'Submitted',
    'Under Review',
    'Action Taken',
    'Resolved',
  ];

  int get _currentStepIndex {
    return switch (item.status) {
      'reviewing' => 1,
      'action_taken' => 2,
      'resolved' || 'dismissed' => 3,
      _ => 0,
    };
  }

  String? _timestampFor(int index) {
    int? epoch;
    if (index == 0) {
      epoch = item.timeline
          .where((e) => e.status == 'pending')
          .map((e) => e.at)
          .firstOrNull;
      epoch ??= item.createdAt;
    } else if (index == 1 && _currentStepIndex >= 1) {
      epoch = item.timeline
          .where((e) => e.status == 'reviewing')
          .map((e) => e.at)
          .firstOrNull;
    } else if (index == 3 && _currentStepIndex >= 3) {
      epoch = item.timeline
          .where((e) => e.status == 'resolved' || e.status == 'dismissed')
          .map((e) => e.at)
          .firstOrNull;
      epoch ??= item.updatedAt;
    }
    if (epoch == null || epoch <= 0) return null;
    return DateFormat('MMM d').format(
      DateTime.fromMillisecondsSinceEpoch(epoch * 1000).toLocal(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final activeIndex = _currentStepIndex;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (int i = 0; i < _steps.length; i++) ...[
          Expanded(
            child: Column(
              children: [
                Row(
                  children: [
                    if (i > 0)
                      Expanded(
                        child: Container(
                          height: 2,
                          color:
                              i <= activeIndex ? cs.primary : cs.outlineVariant,
                        ),
                      )
                    else
                      const Expanded(child: SizedBox.shrink()),
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i <= activeIndex
                            ? cs.primary
                            : cs.surfaceContainerHighest,
                        border: Border.all(
                          color:
                              i <= activeIndex ? cs.primary : cs.outlineVariant,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: i <= activeIndex
                          ? HugeIcon(
                              icon: HugeIcons.strokeRoundedTick02,
                              color: cs.onPrimary,
                              size: 12,
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (i < _steps.length - 1)
                      Expanded(
                        child: Container(
                          height: 2,
                          color:
                              i < activeIndex ? cs.primary : cs.outlineVariant,
                        ),
                      )
                    else
                      const Expanded(child: SizedBox.shrink()),
                  ],
                ),
                const SizedBox(height: FlexiyoSpacing.s6),
                Text(
                  _steps[i],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: FlexiyoText.sizeXs,
                    fontWeight:
                        i <= activeIndex ? FontWeight.w600 : FontWeight.w400,
                    color:
                        i <= activeIndex ? cs.onSurface : cs.onSurfaceVariant,
                  ),
                ),
                if (_timestampFor(i) case final ts?) ...[
                  const SizedBox(height: 2),
                  Text(
                    ts,
                    style: TextStyle(
                      fontSize: 10,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _EmptyReports extends StatelessWidget {
  const _EmptyReports({required this.filterLabel});

  final String filterLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: FlexiyoSpacing.s24),
      child: Column(
        children: [
          HugeIcon(
            icon: HugeIcons.strokeRoundedShield01,
            color: cs.outline,
            size: 40,
          ),
          const SizedBox(height: FlexiyoSpacing.s12),
          Text(
            filterLabel == 'All'
                ? 'No reports submitted yet.'
                : 'No $filterLabel reports.',
            style: TextStyle(
              fontSize: FlexiyoText.sizeMd,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Reports you submit will appear here with live status updates.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: FlexiyoText.sizeSm,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReportsSkeleton extends StatelessWidget {
  const _ReportsSkeleton();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListView.separated(
      padding: const EdgeInsets.all(FlexiyoSpacing.s16),
      itemCount: 3,
      separatorBuilder: (_, __) => const SizedBox(height: FlexiyoSpacing.s12),
      itemBuilder: (_, __) => Container(
        height: 76,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(FlexiyoRadius.lg),
        ),
      ),
    );
  }
}

dynamic _typeIcon(String type) {
  return switch (type) {
    'flick' => HugeIcons.strokeRoundedVideo01,
    'chat' => HugeIcons.strokeRoundedMessage01,
    'message' => HugeIcons.strokeRoundedComment01,
    _ => HugeIcons.strokeRoundedUser,
  };
}

ReportTargetType _parseTargetType(String type) {
  return ReportTargetType.values.firstWhere(
    (e) => e.name == type,
    orElse: () => ReportTargetType.profile,
  );
}

String _reasonLabel(String raw) {
  return ReportReasonOption.values
      .firstWhere(
        (e) => e.value == raw,
        orElse: () => ReportReasonOption.other,
      )
      .label;
}
