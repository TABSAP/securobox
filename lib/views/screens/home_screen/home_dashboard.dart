import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:video_player_app/models/app_models.dart';
import 'package:video_player_app/notifications_screen/notification_preview_sheet.dart';
import 'package:video_player_app/services/media_service.dart';
import 'package:video_player_app/utils/app_rating.dart';
import 'package:video_player_app/utils/app_update_controller.dart';
import 'package:video_player_app/utils/category_service.dart';
import 'package:video_player_app/utils/category_lock_service.dart';
import 'package:video_player_app/utils/category_style.dart';
import 'package:video_player_app/utils/flush_bar_helper.dart';
import 'package:video_player_app/utils/liquid_colors.dart';
import 'package:video_player_app/utils/media_helper.dart';
import 'package:video_player_app/utils/media_opener.dart';
import 'package:video_player_app/utils/media_importer.dart';
import 'package:video_player_app/utils/notification_service.dart';
import 'package:video_player_app/utils/responsive.dart';
import 'package:video_player_app/utils/session_manager.dart';
import 'package:video_player_app/utils/vault_context.dart';
import 'package:video_player_app/views/screens/categories/category_management_screen.dart';
import 'package:video_player_app/views/screens/deleted_video_screen/deleted_video_screen.dart';
import 'package:video_player_app/views/screens/home_screen/home_screen.dart';
import 'package:video_player_app/views/screens/secure_camera/secure_camera_screen.dart';
import 'package:video_player_app/widgets/app_loader.dart';
import 'package:video_player_app/widgets/app_section_header.dart';
import 'package:video_player_app/widgets/app_spacing.dart';
import 'package:video_player_app/widgets/app_update_dialog.dart';
import 'package:video_player_app/widgets/liquid_bottom_nav.dart';
import 'package:video_player_app/widgets/liquid_glass_surface.dart';
import 'package:video_player_app/widgets/vault_thumbnail.dart';

class HomeDashboard extends StatefulWidget {
  const HomeDashboard({super.key});

  @override
  State<HomeDashboard> createState() => HomeDashboardState();
}

class HomeDashboardState extends State<HomeDashboard> {
  static const int _dashboardCategoryLimit = 6;

  final MediaService _mediaService = MediaService();
  final TextEditingController _searchController = TextEditingController();
  List<VideoItem> _all = const [];
  List<CategoryInfo> _categories = const [];
  Set<String> _lockedCategoryKeys = const {};
  bool _loading = true;
  bool _isImportFlowActive = false;
  String _query = '';
  int _deletedCount = 0;

  @override
  void initState() {
    super.initState();
    _load();
    MediaService.revision.addListener(_onRevision);
    CategoryService.revision.addListener(_onRevision);
    _searchController.addListener(() {
      final q = _searchController.text.trim();
      if (q != _query) setState(() => _query = q);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maybeShowUpdatePrompt();
    });
  }

  @override
  void dispose() {
    MediaService.revision.removeListener(_onRevision);
    CategoryService.revision.removeListener(_onRevision);
    _searchController.dispose();
    super.dispose();
  }

  void _onRevision() {
    if (mounted) _load();
  }

  Future<void> _maybeShowUpdatePrompt() async {
    if (!mounted || VaultContext.instance.isDecoy || !_isHomeForeground) return;
    if (AppNav.tab.value != 0 ||
        SessionManager.instance.shouldLock.value ||
        _isImportFlowActive) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;

    final prompt = await AppUpdateController.instance.checkForPrompt();
    if (!mounted || prompt == null || !_isHomeForeground) return;

    // The user may have navigated, started an import or been locked while the
    // check was in flight. Never interrupt those flows with an update prompt.
    if (VaultContext.instance.isDecoy ||
        !_isHomeForeground ||
        AppNav.tab.value != 0 ||
        SessionManager.instance.shouldLock.value ||
        _isImportFlowActive) {
      return;
    }
    final currentRoute = ModalRoute.of(context);
    if (currentRoute != null && !currentRoute.isCurrent) return;
    if (!mounted) return;

    final action = await showAppUpdateDialog(
      context,
      mandatory: prompt.mandatory,
      onUpdateNow: () => AppUpdateController.instance.openStore(prompt),
    );
    if (!prompt.mandatory &&
        (action == null || action == AppUpdateAction.later)) {
      await AppUpdateController.instance.rememberLater(prompt);
    }
  }

  bool get _isHomeForeground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  Future<void> refresh() => _load();

  void resetToTop() {
    if (_searchController.text.isNotEmpty) {
      _searchController.clear();
    }
  }

  Future<void> _load() async {
    final media = await _mediaService.loadMedia();
    final cats = await CategoryService.instance.load();
    final deleted = await _mediaService.getDeletedMedia();
    final locked = await CategoryLockService.instance.lockedKeys();
    final deletedCount = deleted.where((m) => !m.isHidden).length;
    if (!mounted) return;
    setState(() {
      _all = media;
      _categories = cats.where((c) => !c.hidden).toList();
      _lockedCategoryKeys = locked;
      _deletedCount = deletedCount;
      _loading = false;
    });
  }

  List<VideoItem> get _accessibleItems => _all.where((item) {
    if (item.isFavorite && _lockedCategoryKeys.contains('favorites')) {
      return false;
    }
    return !_lockedCategoryKeys.contains(item.category.toLowerCase());
  }).toList();

  int _countFor(CategoryInfo cat) {
    if (cat.type == 'favorite') {
      return _all.where((m) => m.isFavorite).length;
    }
    if (cat.isDefault && cat.type != null) {
      return _all.where((m) => m.type == cat.type).length;
    }
    final lower = cat.key.toLowerCase();
    return _all.where((m) => m.category.toLowerCase() == lower).length;
  }

  void _openCategoryInfo(CategoryInfo cat) {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) {
          if (cat.type == 'favorite') {
            return HomeScreen(
              initialCategory: 'Favorites',
              screenTitle: cat.name,
            );
          }
          if (cat.isDefault && cat.type != null) {
            return HomeScreen(typeFilter: cat.type, screenTitle: cat.name);
          }
          return HomeScreen(initialCategory: cat.key, screenTitle: cat.name);
        },
      ),
    );
  }

  Future<void> _openManageCategories() async {
    HapticFeedback.lightImpact();
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const CategoryManagementScreen()));
    if (mounted) _load();
  }

  Future<void> _openItem(VideoItem item) async {
    HapticFeedback.selectionClick();
    await openVaultMedia(context, item, onChanged: _load);
  }

  void _openRecent() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const HomeScreen(screenTitle: 'Recently Added'),
      ),
    );
  }

  Widget _seeAll(VoidCallback onTap, {String label = 'View all'}) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: LiquidColors.indigo,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: LiquidColors.indigo,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openSecureCamera() async {
    HapticFeedback.lightImpact();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SecureCameraScreen()),
    );
  }

  Future<void> _openRecycleBin() async {
    HapticFeedback.lightImpact();
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DeletedVideosScreen(onVideosChanged: _load),
      ),
    );
    if (mounted) _load();
  }

  void _openNotifications() {
    HapticFeedback.lightImpact();
    NotificationPreviewSheet.show(context);
  }

  Widget _countBadge(int count) {
    return Positioned(
      right: 4,
      top: 8,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        constraints: const BoxConstraints(minWidth: 16),
        decoration: BoxDecoration(
          color: LiquidColors.error,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: LiquidColors.backgroundDeep, width: 1.5),
        ),
        alignment: Alignment.center,
        child: Text(
          count > 99 ? '99+' : '$count',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 9,
            fontWeight: FontWeight.w800,
            height: 1.2,
          ),
        ),
      ),
    );
  }

  Widget _recycleBinAction() {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _appBarAction(
          Icons.delete_outline_rounded,
          'Recycle Bin',
          _openRecycleBin,
        ),
        if (_deletedCount > 0) _countBadge(_deletedCount),
      ],
    );
  }

  Widget _notificationsAction() {
    return ValueListenableBuilder<int>(
      valueListenable: NotificationService.instance.unreadCount,
      builder: (context, count, _) {
        return Stack(
          clipBehavior: Clip.none,
          children: [
            _appBarAction(
              Icons.notifications_none_rounded,
              'Notifications',
              _openNotifications,
            ),
            if (count > 0) _countBadge(count),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: theme.scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        titleSpacing: 20,
        title: Text(
          'Library',
          style: TextStyle(
            color: theme.colorScheme.onSurface,
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.2,
          ),
        ),
        actions: [
          _notificationsAction(),
          const SizedBox(width: 8),
          _appBarAction(
            Icons.photo_camera_rounded,
            'Secure Camera',
            _openSecureCamera,
          ),
          const SizedBox(width: 8),
          _recycleBinAction(),
          const SizedBox(width: 12),
        ],
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 88),
        child: _importFab(),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final inset = context.contentInset(phone: 16);
    return Stack(
      fit: StackFit.expand,
      children: [
        const _LibraryAmbientBackground(),
        Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 0, inset, AppSpace.sm),
              child: _searchBar(),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: AppLoader(size: 34))
                  : _query.isNotEmpty
                  ? _searchResults(inset)
                  : _dashboardContent(inset),
            ),
          ],
        ),
      ],
    );
  }

  Widget _dashboardContent(double inset) {
    final recent = _accessibleItems.take(10).toList();
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.only(bottom: AppSpace.xl + 40),
      children: [
        if (recent.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: AppSectionHeader(
              label: 'Recently added',
              caption: 'Your latest additions',
              trailing: _seeAll(_openRecent),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          _recentCarousel(recent, inset),
          const SizedBox(height: AppSpace.lg),
        ],
        Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppSectionHeader(label: 'Categories', trailing: _manageButton()),
              const SizedBox(height: AppSpace.sm),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                mainAxisSpacing: AppSpace.sm + 2,
                crossAxisSpacing: AppSpace.sm + 2,
                childAspectRatio: 1.25,
                children: [
                  for (final c in _categories.take(_dashboardCategoryLimit))
                    _categoryCard(c),
                ],
              ),
              if (_categories.length > _dashboardCategoryLimit) ...[
                const SizedBox(height: AppSpace.sm),
                Center(
                  child: _seeAll(
                    _openManageCategories,
                    label: 'View all ${_categories.length} categories',
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _searchResults(double inset) {
    final q = _query.toLowerCase();
    final catCards = <Widget>[
      for (final c in _categories)
        if (c.name.toLowerCase().contains(q)) _categoryCard(c),
    ];
    final files = _accessibleItems
        .where(
          (m) =>
              m.title.toLowerCase().contains(q) ||
              m.category.toLowerCase().contains(q),
        )
        .toList();

    if (catCards.isEmpty && files.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Text(
            'No matches for "$_query"',
            style: TextStyle(
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: 0.58),
              fontSize: 14,
            ),
          ),
        ),
      );
    }

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(inset, AppSpace.xs, inset, AppSpace.xl + 40),
      children: [
        if (catCards.isNotEmpty) ...[
          const AppSectionHeader(label: 'Categories'),
          const SizedBox(height: AppSpace.sm),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: AppSpace.sm + 2,
            crossAxisSpacing: AppSpace.sm + 2,
            childAspectRatio: 1.25,
            children: catCards,
          ),
          const SizedBox(height: AppSpace.lg),
        ],
        if (files.isNotEmpty) ...[
          AppSectionHeader(label: 'Files (${files.length})'),
          const SizedBox(height: AppSpace.sm),
          for (final m in files) _fileResultRow(m),
        ],
      ],
    );
  }

  Widget _searchBar() {
    return _LibraryGlassPanel(
      radius: 18,
      child: TextField(
        controller: _searchController,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: 15,
        ),
        cursorColor: LiquidColors.indigo,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          isDense: true,
          filled: false,
          hintText: 'Search',
          hintStyle: TextStyle(
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.48),
            fontSize: 15,
          ),
          prefixIcon: Icon(
            Icons.search_rounded,
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.50),
            size: 20,
          ),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: Icon(
                    Icons.close_rounded,
                    color: Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.58),
                    size: 20,
                  ),
                  onPressed: () {
                    _searchController.clear();
                    FocusScope.of(context).unfocus();
                  },
                ),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
        ),
      ),
    );
  }

  Widget _fileResultRow(VideoItem m) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.sm),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: () => _openItem(m),
          child: _LibraryGlassPanel(
            radius: AppRadius.lg,
            padding: const EdgeInsets.all(AppSpace.sm + 2),
            child: Row(
              children: [
                VaultThumbnail(
                  item: m,
                  width: 46,
                  height: 46,
                  radius: 12,
                  iconSize: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        m.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${m.type.toUpperCase()}  ·  ${m.category}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Theme.of(
                            context,
                          ).colorScheme.onSurface.withValues(alpha: 0.52),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.48),
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _manageButton() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _openManageCategories,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              Icon(Icons.tune_rounded, color: LiquidColors.indigo, size: 16),
              const SizedBox(width: 4),
              Text(
                'Manage',
                style: TextStyle(
                  color: LiquidColors.indigo,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _importFab() {
    return _PremiumImportFab(onPressed: _importFlow);
  }

  Future<void> _importFlow() async {
    if (_isImportFlowActive || !mounted) return;
    _isImportFlowActive = true;
    HapticFeedback.lightImpact();
    try {
      final items = <PickedMedia>[];
      SessionManager.instance.beginTrustedInteraction();
      try {
        FocusManager.instance.primaryFocus?.unfocus();
        final result = await FilePicker.platform.pickFiles(
          type: FileType.any,
          allowMultiple: true,
          withData: false,
        );
        if (result == null || result.files.isEmpty) {
          await SessionManager.instance.markActive();
          return;
        }
        for (final pf in result.files) {
          final path = pf.path;
          if (path != null && await File(path).exists()) {
            items.add(
              PickedMedia(
                File(path),
                identifier: pf.identifier,
                originalName: pf.name,
                origin: 'file',
              ),
            );
          }
        }
      } catch (e) {
        if (mounted) {
          FlushBarHelper.flushBarErrorMessage(
            'Couldn\'t read files: $e',
            context,
          );
        }
        return;
      } finally {
        SessionManager.instance.endTrustedInteraction();
      }

      if (items.isEmpty || !mounted) return;

      await _runImportInto(items, null);
    } finally {
      _isImportFlowActive = false;
    }
  }

  Future<void> _runImportInto(List<PickedMedia> items, String? category) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => Center(
        child: AppLoader(
          size: 56,
          label:
              'Encrypting ${items.length} file${items.length == 1 ? '' : 's'}…',
        ),
      ),
    );
    SessionManager.instance.beginTrustedInteraction();
    ImportResult? res;
    try {
      res = await MediaImporter.instance.importFiles(
        items: items,
        category: category,
      );
    } catch (_) {
    } finally {
      SessionManager.instance.endTrustedInteraction();
    }

    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    await _load();
    if (!mounted) return;

    if (res != null && res.added > 0) {
      FlushBarHelper.flushBarSuccessMessage(
        '${res.added} file${res.added == 1 ? '' : 's'} added to ${category ?? 'your vault'}',
        context,
      );
      unawaited(
        NotificationService.instance.addEvent(
          title: 'Files added to your vault',
          body:
              '${res.added} file${res.added == 1 ? '' : 's'} were encrypted and added.',
          kind: 'info',
        ),
      );
      AppRating.recordImportAndMaybeAsk();
    } else {
      FlushBarHelper.flushBarErrorMessage('Nothing was imported', context);
    }
  }

  Widget _categoryCard(CategoryInfo cat) {
    final count = _countFor(cat);
    final isDefault = cat.isDefault && cat.type != null;
    final color = CategoryStyle.forCategory(cat.name);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openCategoryInfo(cat),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: _LibraryGlassPanel(
          radius: AppRadius.lg,
          padding: const EdgeInsets.all(AppSpace.sm + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: isDark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  isDefault
                      ? (cat.type == 'favorite'
                            ? Icons.favorite_rounded
                            : MediaHelper.getMediaIcon(cat.type!))
                      : Icons.folder_rounded,
                  color: color,
                  size: 20,
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    cat.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$count ${count == 1 ? 'item' : 'items'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: 0.52),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recentCarousel(List<VideoItem> items, double inset) {
    return SizedBox(
      height: 96,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: inset),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (_, i) => _recentCard(items[i]),
      ),
    );
  }

  Widget _recentCard(VideoItem m) {
    const double size = 62;
    return GestureDetector(
      onTap: () => _openItem(m),
      child: SizedBox(
        width: 64,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            VaultThumbnail(
              item: m,
              width: size,
              height: size,
              radius: 14,
              iconSize: 24,
            ),
            const SizedBox(height: 7),
            Text(
              m.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: 0.70),
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _appBarAction(IconData icon, String tooltip, VoidCallback onTap) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Tooltip(
        message: tooltip,
        child: LiquidGlassSurface(
          borderRadius: 14,
          blur: 18,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: 44,
                height: 44,
                child: Icon(icon, color: theme.colorScheme.onSurface, size: 20),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PremiumImportFab extends StatelessWidget {
  final VoidCallback onPressed;

  const _PremiumImportFab({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: 'Import media',
      child: LiquidGlassSurface(
        borderRadius: 19,
        blur: 22,
        child: SizedBox(
          width: 56,
          height: 56,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(19),
              splashColor: Colors.white.withValues(alpha: 0.24),
              highlightColor: Colors.white.withValues(alpha: 0.10),
              child: Center(
                child: Icon(
                  Icons.add_to_photos_rounded,
                  color: theme.colorScheme.onSurface,
                  size: 26,
                  shadows: [
                    Shadow(
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.30,
                      ),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryAmbientBackground extends StatelessWidget {
  const _LibraryAmbientBackground();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final background = Theme.of(context).scaffoldBackgroundColor;
    return DecoratedBox(
      decoration: BoxDecoration(color: background),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: -100,
            right: -110,
            child: IgnorePointer(
              child: Container(
                width: 300,
                height: 300,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      LiquidColors.indigo.withValues(
                        alpha: isDark ? 0.18 : 0.075,
                      ),
                      LiquidColors.indigo.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 70,
            left: -150,
            child: IgnorePointer(
              child: Container(
                width: 280,
                height: 280,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      LiquidColors.accentBlue.withValues(
                        alpha: isDark ? 0.12 : 0.05,
                      ),
                      LiquidColors.accentBlue.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LibraryGlassPanel extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  const _LibraryGlassPanel({
    required this.child,
    this.radius = 20,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    return LiquidGlassSurface(
      borderRadius: radius,
      blur: 18,
      padding: padding,
      child: child,
    );
  }
}
