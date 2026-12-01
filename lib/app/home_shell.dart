part of mcdev_income_app;

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    this.developmentSupported,
    this.developmentPageBuilder,
    this.developmentSupportProbe,
    this.resourceCenterPageBuilder,
  });

  final bool? developmentSupported;
  final WidgetBuilder? developmentPageBuilder;
  final Future<bool> Function()? developmentSupportProbe;
  final WidgetBuilder? resourceCenterPageBuilder;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final _pagesKey = GlobalKey();
  int _index = 0;
  bool _resourceCenterVisited = false;
  bool _developmentSupported = false;
  bool _developmentVisited = false;
  StreamSubscription<String?>? _expiredSubscription;
  bool _expiredPromptVisible = false;
  bool _expiredPromptDismissed = false;

  @override
  void initState() {
    super.initState();
    _developmentSupported = widget.developmentSupported ?? false;
    if (widget.developmentSupported == null) _detectDevelopment();
    _expiredSubscription = LoginCookieHelper.onSessionExpired.listen(
      _showSessionExpiredPrompt,
    );
    LoginCookieHelper.sessionRevision.addListener(_onSessionRevisionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkExpiredSessionOnLaunch();
    });
  }

  @override
  void dispose() {
    _expiredSubscription?.cancel();
    LoginCookieHelper.sessionRevision.removeListener(_onSessionRevisionChanged);
    super.dispose();
  }

  void _onSessionRevisionChanged() {
    _expiredPromptDismissed = false;
  }

  Future<void> _checkExpiredSessionOnLaunch() async {
    final session = await LoginCookieHelper.readLoginSession();
    if (!mounted) return;
    if (session != null && session.isExpired) {
      await _showSessionExpiredPrompt(session.email);
    }
  }

  Future<void> _showSessionExpiredPrompt(String? email) async {
    if (!mounted || _expiredPromptVisible || _expiredPromptDismissed) return;
    _expiredPromptVisible = true;
    bool? goLogin;
    try {
      goLogin = await showOreDialog<bool>(
        context: context,
        builder: (dialogContext) => OreAlertDialog(
          title: const Text('登录已过期'),
          content: Text(
            email != null && email.isNotEmpty
                ? '账号 $email 的登录凭证已过期，请重新登录。'
                : '登录凭证已过期，请重新登录。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('稍后'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('去登录'),
            ),
          ],
        ),
      );
    } finally {
      _expiredPromptVisible = false;
    }
    if (!mounted) return;
    if (goLogin == true) {
      final result = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => const LoginPage()),
      );
      if (result != true) {
        _expiredPromptDismissed = true;
      }
    } else {
      _expiredPromptDismissed = true;
    }
  }

  int get _resourceCenterIndex => _titles.indexOf('资源中心');
  int get _developmentIndex => _titles.indexOf('开发');
  int get _settingsIndex => _titles.indexOf('设置');

  Future<void> _detectDevelopment() async {
    final supported =
        await (widget.developmentSupportProbe ?? supportsDevelopment)();
    if (!mounted || !supported) return;
    setState(() {
      final wasSettings = _index == _settingsIndex;
      _developmentSupported = true;
      if (wasSettings) {
        _index = _settingsIndex;
      }
    });
  }

  void _select(int value) => setState(() {
    _index = value;
    if (value == _resourceCenterIndex) _resourceCenterVisited = true;
    if (_developmentSupported && value == _developmentIndex) {
      _developmentVisited = true;
    }
  });

  List<String> get _titles => [
    '主页',
    '收益汇总',
    'Mod 列表',
    '资源管理',
    '资源中心',
    if (_developmentSupported) '开发',
    '设置',
  ];
  List<(IconData, String)> _navEntriesFor({required bool isWide}) => [
    (Icons.home, '主页'),
    (Icons.query_stats, '收益'),
    (Icons.view_list, 'Mod'),
    (Icons.inventory_2, '资源'),
    (Icons.storefront, isWide ? '资源中心' : '商店'),
    if (_developmentSupported) (Icons.code, '开发'),
    (Icons.settings, '设置'),
  ];

  List<Widget> get _pages => [
    const HomePage(),
    const IncomePage(),
    const ModsPage(),
    const ResourceManagementPage(),
    _resourceCenterVisited
        ? KeyedSubtree(
            key: const ValueKey('shell-resource-center'),
            child:
                widget.resourceCenterPageBuilder?.call(context) ??
                const ResourceCenterPage(),
          )
        : const SizedBox.shrink(key: ValueKey('shell-resource-center')),
    if (_developmentSupported)
      _developmentVisited
          ? KeyedSubtree(
              key: const ValueKey('shell-development'),
              child:
                  widget.developmentPageBuilder?.call(context) ??
                  const DevelopmentPage(),
            )
          : const SizedBox.shrink(key: ValueKey('shell-development')),
    const SettingsPage(key: ValueKey('shell-settings')),
  ];

  double _navLabelWidth(BuildContext context, String label) {
    final style = OreTheme.of(context).typography.label;
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    return painter.width;
  }

  bool _canShowNavLabels(
    BuildContext context,
    List<(IconData, String)> navEntries,
    double? buttonWidth,
  ) {
    if (buttonWidth == null) {
      return true;
    }
    final ore = OreTheme.of(context);
    final padding = ore.borderWidth * OreTokens.buttonPadMdHUnits;
    final iconSize = 16.0;
    final gap = OreTokens.gapXs;
    final maxLabelWidth = navEntries
        .map((entry) => _navLabelWidth(context, entry.$2))
        .fold<double>(0, (value, element) => element > value ? element : value);
    final neededWidth = padding * 2 + iconSize + gap + maxLabelWidth;
    return buttonWidth >= neededWidth;
  }

  List<Widget> _buildNavItems(
    BuildContext context,
    List<(IconData, String)> navEntries, {
    double? buttonWidth,
  }) {
    final showLabels = _canShowNavLabels(context, navEntries, buttonWidth);
    return navEntries.map((entry) {
      final icon = OrePixelIcon(icon: entry.$1, size: 16);
      if (!showLabels) {
        return icon;
      }
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: OreTokens.gapXs),
          Text(entry.$2),
        ],
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isWide = width >= 900;
    final ore = OreTheme.of(context);
    final navEntries = _navEntriesFor(isWide: isWide);
    final navCount = navEntries.length;
    final overlap = ore.borderWidth;
    final mobileButtonWidth = (width + overlap * (navCount - 1)) / navCount;
    final maxRailLabelWidth = navEntries
        .map((entry) => _navLabelWidth(context, entry.$2))
        .fold<double>(0, (value, element) => element > value ? element : value);
    final railButtonWidth = max(
      OreTokens.controlHeightMd * 3,
      ore.borderWidth * OreTokens.buttonPadMdHUnits * 2 +
          16 +
          OreTokens.gapXs +
          maxRailLabelWidth +
          OreTokens.gapSm,
    );
    final navPalette = _fixedBarPalette();
    final navItems = _buildNavItems(
      context,
      navEntries,
      buttonWidth: isWide ? null : mobileButtonWidth,
    );

    final pages = IndexedStack(key: _pagesKey, index: _index, children: _pages);

    return Scaffold(
      appBar: buildOreAppBar(
        context,
        title: _titles[_index],
        actions: const [MailboxButton()],
      ),
      body: isWide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: double.infinity,
                  child: OreSurface(
                    color: navPalette.background,
                    borderColor: navPalette.border,
                    highlightColor: navPalette.highlight,
                    shadowColor: navPalette.shadow,
                    borderWidth: ore.borderWidth,
                    depth: ore.borderWidth * 2,
                    highlightDepth: ore.borderWidth,
                    shadowDepth: ore.borderWidth * 2,
                    padding: EdgeInsets.zero,
                    child: OreChoiceButtons(
                      items: navItems,
                      selectedIndex: _index,
                      onChanged: _select,
                      dock: OreChoiceDock.left,
                      buttonWidth: railButtonWidth,
                      fullWidth: true,
                    ),
                  ),
                ),
                Expanded(child: pages),
              ],
            )
          : pages,
      bottomNavigationBar: isWide
          ? null
          : SafeArea(
              top: false,
              child: !_canShowNavLabels(context, navEntries, mobileButtonWidth)
                  ? ColoredBox(
                      color: navPalette.background,
                      child: Row(
                        children: [
                          for (var i = 0; i < navEntries.length; i++)
                            Expanded(
                              child: OreIconButton(
                                icon: OrePixelIcon(
                                  icon: navEntries[i].$1,
                                  size: 20,
                                ),
                                tooltip: navEntries[i].$2,
                                color: i == _index
                                    ? ore.colors.success
                                    : ore.colors.textPrimary,
                                onPressed: () => _select(i),
                              ),
                            ),
                        ],
                      ),
                    )
                  : OreChoiceButtons(
                      items: navItems,
                      selectedIndex: _index,
                      onChanged: _select,
                      dock: OreChoiceDock.bottom,
                      buttonWidth: mobileButtonWidth,
                    ),
            ),
    );
  }
}
