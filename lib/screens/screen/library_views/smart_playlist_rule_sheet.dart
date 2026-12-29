import 'package:Bloomee/core/theme/afterglow_ui.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/recommendations/smart_playlists.dart';
import 'package:flutter/material.dart';

/// Modal bottom sheet for creating or editing a custom live [SmartPlaylistRule].
/// Uses lightweight translucent obsidian panels (no extra stacked shaders).
class SmartPlaylistRuleSheet extends StatefulWidget {
  final SmartPlaylistRule? initialRule;
  final List<String> availableGenres;
  final List<String> availableLanguages;
  final Future<void> Function(SmartPlaylistRule rule)? onSave;
  final Future<void> Function(String ruleId)? onDelete;

  const SmartPlaylistRuleSheet({
    super.key,
    this.initialRule,
    this.availableGenres = const [],
    this.availableLanguages = const [],
    this.onSave,
    this.onDelete,
  });

  static Future<bool> open(
    BuildContext context, {
    SmartPlaylistRule? initialRule,
    List<String> availableGenres = const [],
    List<String> availableLanguages = const [],
    Future<void> Function(SmartPlaylistRule rule)? onSave,
    Future<void> Function(String ruleId)? onDelete,
  }) async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xF2100C16),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      builder: (_) => SmartPlaylistRuleSheet(
        initialRule: initialRule,
        availableGenres: availableGenres,
        availableLanguages: availableLanguages,
        onSave: onSave,
        onDelete: onDelete,
      ),
    );
    return result == true;
  }

  @override
  State<SmartPlaylistRuleSheet> createState() => _SmartPlaylistRuleSheetState();
}

class _SmartPlaylistRuleSheetState extends State<SmartPlaylistRuleSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _genreCtrl;
  late final TextEditingController _langCtrl;

  late int? _daysBack;
  late int _minPlays;
  late bool _likedOnly;
  late bool _offlineOnly;
  late SmartPlaylistSort _sort;
  bool _saving = false;

  bool get _isEditing => widget.initialRule != null;

  @override
  void initState() {
    super.initState();
    final r = widget.initialRule;
    _nameCtrl = TextEditingController(text: r?.name ?? '');
    _genreCtrl = TextEditingController(text: r?.genre ?? '');
    _langCtrl = TextEditingController(text: r?.language ?? '');
    _daysBack = r == null ? 30 : r.daysBack;
    _minPlays = r?.minPlays ?? 1;
    _likedOnly = r?.likedOnly ?? false;
    _offlineOnly = r?.offlineOnly ?? false;
    _sort = r?.sort ?? SmartPlaylistSort.mostPlayed;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _genreCtrl.dispose();
    _langCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      SnackbarService.showMessage('Give your smart playlist a name');
      return;
    }
    setState(() => _saving = true);
    try {
      final id = widget.initialRule?.id ??
          'rule_${DateTime.now().microsecondsSinceEpoch}';
      final rule = SmartPlaylistRule(
        id: id,
        name: name,
        daysBack: _daysBack,
        minPlays: _minPlays,
        genre: _genreCtrl.text.trim().isEmpty ? null : _genreCtrl.text.trim(),
        language: _langCtrl.text.trim().isEmpty ? null : _langCtrl.text.trim(),
        likedOnly: _likedOnly,
        offlineOnly: _offlineOnly,
        sort: _sort,
        limit: widget.initialRule?.limit ?? 40,
      );
      if (widget.onSave != null) {
        await widget.onSave!(rule);
      } else {
        await SmartPlaylistsStore.upsertRule(rule);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      SnackbarService.showMessage('Could not save smart playlist rule');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final existing = widget.initialRule;
    if (existing == null || _saving) return;
    setState(() => _saving = true);
    try {
      if (widget.onDelete != null) {
        await widget.onDelete!(existing.id);
      } else {
        await SmartPlaylistsStore.deleteRule(existing.id);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      SnackbarService.showMessage('Could not delete rule');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 16 + insets;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.90;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: Colors.white.withValues(alpha: 0.24),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _isEditing ? 'Edit Smart Rule' : 'New Smart Playlist',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Unageo',
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: AppTheme.primaryColor1,
                    ),
                  ),
                ),
                AfterglowIconButton(
                  icon: Icons.close_rounded,
                  size: 34,
                  iconSize: 18,
                  onPressed: () => Navigator.of(context).maybePop(false),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(18, 8, 18, bottomPad),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _FieldLabel('NAME'),
                  const SizedBox(height: 6),
                  _GlassField(
                    controller: _nameCtrl,
                    hint: 'e.g. Heavy Rotation Favorites',
                    key: const ValueKey('smart_rule_name_field'),
                  ),
                  const SizedBox(height: 14),
                  const _FieldLabel('TIME WINDOW'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final (days, label) in const [
                        (7, '7D'),
                        (30, '30D'),
                        (90, '90D'),
                        (365, 'Year'),
                        (null, 'All'),
                      ])
                        _RuleChip(
                          key: ValueKey('smart_rule_days_${days ?? 'all'}'),
                          label: label,
                          active: _daysBack == days,
                          onTap: () => setState(() => _daysBack = days),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const _FieldLabel('MINIMUM PLAYS'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final (plays, label) in const [
                        (0, 'Any'),
                        (1, '1+'),
                        (2, '2+'),
                        (3, '3+'),
                        (5, '5+'),
                        (10, '10+'),
                      ])
                        _RuleChip(
                          key: ValueKey('smart_rule_min_$plays'),
                          label: label,
                          active: _minPlays == plays,
                          onTap: () => setState(() => _minPlays = plays),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const _FieldLabel('FILTERS'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _RuleChip(
                        key: const ValueKey('smart_rule_liked_toggle'),
                        label: 'Liked only',
                        icon: Icons.favorite_rounded,
                        active: _likedOnly,
                        onTap: () => setState(() => _likedOnly = !_likedOnly),
                      ),
                      _RuleChip(
                        key: const ValueKey('smart_rule_offline_toggle'),
                        label: 'Offline only',
                        icon: Icons.download_done_rounded,
                        active: _offlineOnly,
                        onTap: () =>
                            setState(() => _offlineOnly = !_offlineOnly),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const _FieldLabel('GENRE (OPTIONAL)'),
                  const SizedBox(height: 6),
                  _GlassField(
                    controller: _genreCtrl,
                    hint: 'Any genre',
                    onChanged: (_) => setState(() {}),
                  ),
                  if (widget.availableGenres.isNotEmpty) ...[
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final g in widget.availableGenres.take(8))
                          _RuleChip(
                            label: g,
                            active: _genreCtrl.text.trim().toLowerCase() ==
                                g.toLowerCase(),
                            onTap: () => setState(() {
                              _genreCtrl.text =
                                  _genreCtrl.text.trim().toLowerCase() ==
                                          g.toLowerCase()
                                      ? ''
                                      : g;
                            }),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  const _FieldLabel('LANGUAGE (OPTIONAL)'),
                  const SizedBox(height: 6),
                  _GlassField(
                    controller: _langCtrl,
                    hint: 'Any language',
                    onChanged: (_) => setState(() {}),
                  ),
                  if (widget.availableLanguages.isNotEmpty) ...[
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final l in widget.availableLanguages.take(8))
                          _RuleChip(
                            label: l,
                            active: _langCtrl.text.trim().toLowerCase() ==
                                l.toLowerCase(),
                            onTap: () => setState(() {
                              _langCtrl.text =
                                  _langCtrl.text.trim().toLowerCase() ==
                                          l.toLowerCase()
                                      ? ''
                                      : l;
                            }),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  const _FieldLabel('SORT ORDER'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final sort in SmartPlaylistSort.values)
                        _RuleChip(
                          key: ValueKey('smart_rule_sort_${sort.name}'),
                          label: sort.label,
                          active: _sort == sort,
                          onTap: () => setState(() => _sort = sort),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      if (_isEditing) ...[
                        AfterglowIconButton(
                          icon: Icons.delete_outline_rounded,
                          tooltip: 'Delete rule',
                          size: 46,
                          iconSize: 20,
                          glassPill: true,
                          onPressed: _saving ? null : _delete,
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: AfterglowPressSurface(
                          key: const ValueKey('smart_rule_save_button'),
                          borderRadius: BorderRadius.circular(999),
                          pressScale: 0.97,
                          onTap: _saving ? null : _save,
                          child: Container(
                            height: 46,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              gradient: const LinearGradient(
                                colors: [
                                  AppTheme.accentColor1,
                                  Color(0xFFC4B5FD),
                                ],
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              _saving
                                  ? 'Saving…'
                                  : (_isEditing
                                      ? 'Update Rule'
                                      : 'Save Smart Playlist'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Unageo',
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF130E18),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontFamily: 'Unageo',
        fontSize: 9.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.3,
        color: AppTheme.mutedColor,
      ),
    );
  }
}

class _GlassField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;

  const _GlassField({
    super.key,
    required this.controller,
    required this.hint,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Colors.white.withValues(alpha: 0.055),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 0.85,
        ),
      ),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        style: const TextStyle(
          fontFamily: 'Gilroy',
          fontSize: 14,
          color: AppTheme.primaryColor1,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            fontFamily: 'Gilroy',
            fontSize: 14,
            color: Colors.white.withValues(alpha: 0.36),
          ),
          border: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        ),
      ),
    );
  }
}

class _RuleChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool active;
  final VoidCallback onTap;

  const _RuleChip({
    super.key,
    required this.label,
    this.icon,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AfterglowPressSurface(
      borderRadius: BorderRadius.circular(999),
      pressScale: 0.95,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: active
              ? AppTheme.accentColor1.withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.055),
          border: Border.all(
            color: active
                ? AppTheme.accentColor1.withValues(alpha: 0.65)
                : Colors.white.withValues(alpha: 0.13),
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 13.5,
                color: active
                    ? AppTheme.accentColor1
                    : Colors.white.withValues(alpha: 0.65),
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontFamily: 'Unageo',
                fontSize: 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                color: active
                    ? AppTheme.primaryColor1
                    : Colors.white.withValues(alpha: 0.74),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
