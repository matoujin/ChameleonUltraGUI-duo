import 'package:chameleonultragui/helpers/antigravity_bridge.dart';
import 'package:chameleonultragui/main.dart';
import 'package:chameleonultragui/sharedprefsprovider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

class AntigravityBridgePage extends StatefulWidget {
  const AntigravityBridgePage({super.key});

  @override
  State<AntigravityBridgePage> createState() => _AntigravityBridgePageState();
}

class _AntigravityBridgePageState extends State<AntigravityBridgePage> {
  final TextEditingController _repoController = TextEditingController();
  final TextEditingController _tokenController = TextEditingController();
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();

  final Set<String> _selectedCardIds = <String>{};
  bool _includeDebugLogs = false;
  bool _obscureToken = true;
  bool _busy = false;
  bool _loadingIssues = false;
  String? _statusMessage;
  List<BridgeIssueSummary> _issues = const [];

  @override
  void initState() {
    super.initState();
    final prefs =
        Provider.of<ChameleonGUIState>(context, listen: false).sharedPreferencesProvider;
    _repoController.text = prefs.getAntigravityBridgeRepo();
    _tokenController.text = prefs.getAntigravityBridgeToken();
    if (_tokenController.text.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refreshIssues());
    }
  }

  @override
  void dispose() {
    _repoController.dispose();
    _tokenController.dispose();
    _titleController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  AntigravityBridgeClient? _buildClient(SharedPreferencesProvider prefs) {
    final repo = _repoController.text.trim().isEmpty
        ? defaultAntigravityBridgeRepo
        : _repoController.text.trim();
    final token = _tokenController.text.trim();
    if (token.isEmpty) {
      _showSnack('请先填写 GitHub Fine-grained Token');
      return null;
    }
    prefs.setAntigravityBridgeRepo(repo);
    prefs.setAntigravityBridgeToken(token);
    return AntigravityBridgeClient(repo: repo, token: token);
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> _testConnection() async {
    final prefs = context.read<ChameleonGUIState>().sharedPreferencesProvider;
    final client = _buildClient(prefs);
    if (client == null) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final info = await client.testConnection();
      setState(() => _statusMessage = '已连接：$info');
      await _refreshIssues();
    } catch (e) {
      setState(() => _statusMessage = '连接失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshIssues() async {
    final prefs = context.read<ChameleonGUIState>().sharedPreferencesProvider;
    final token = _tokenController.text.trim();
    if (token.isEmpty) return;
    final repo = _repoController.text.trim().isEmpty
        ? defaultAntigravityBridgeRepo
        : _repoController.text.trim();
    prefs.setAntigravityBridgeRepo(repo);
    prefs.setAntigravityBridgeToken(token);

    setState(() => _loadingIssues = true);
    try {
      final client = AntigravityBridgeClient(repo: repo, token: token);
      final items = await client.listIssues(state: 'open');
      if (mounted) {
        setState(() => _issues = items);
      }
    } catch (e) {
      _showSnack('拉取列表失败：$e');
    } finally {
      if (mounted) setState(() => _loadingIssues = false);
    }
  }

  Future<void> _sendToAntigravity(List<CardSave> allCards) async {
    final prefs = context.read<ChameleonGUIState>().sharedPreferencesProvider;
    final client = _buildClient(prefs);
    if (client == null) return;

    final selectedCards =
        allCards.where((c) => _selectedCardIds.contains(c.id)).toList();
    final note = _noteController.text.trim();
    if (selectedCards.isEmpty && note.isEmpty && !_includeDebugLogs) {
      _showSnack('请至少选择一张卡片、勾选日志或输入要发给 Antigravity 的内容');
      return;
    }

    final rawTitle = _titleController.text.trim();
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : selectedCards.isNotEmpty
            ? 'Chameleon 卡片上报 (${selectedCards.map((c) => c.name).take(2).join(", ")})'
            : 'Chameleon Ultra 任务';

    final labels = selectedCards.isNotEmpty
        ? <String>['chameleon-dump']
        : <String>['agent-task'];

    final body = AntigravityBridgeClient.formatCardsReport(
      cards: selectedCards,
      note: note,
      debugLogs: _includeDebugLogs ? prefs.getLogLines() : const [],
    );

    setState(() => _busy = true);
    try {
      final created = await client.createIssue(
        title: title,
        body: body,
        labels: labels,
      );
      _titleController.clear();
      _noteController.clear();
      _showSnack('已发送至 #${created.number}，切到 Antigravity 让我读取即可');
      await _refreshIssues();
    } catch (e) {
      _showSnack('发送失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openIssueDetail(BridgeIssueSummary issue) async {
    final prefs = context.read<ChameleonGUIState>().sharedPreferencesProvider;
    final client = _buildClient(prefs);
    if (client == null) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _IssueDetailSheet(
        client: client,
        issue: issue,
      ),
    );
    await _refreshIssues();
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<ChameleonGUIState>();
    final prefs = appState.sharedPreferencesProvider;
    final cards = prefs.getCards();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Antigravity 中转'),
        actions: [
          IconButton(
            tooltip: '刷新收件箱',
            onPressed: _loadingIssues ? null : _refreshIssues,
            icon: _loadingIssues
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 700;
          final composer = _buildComposerColumn(prefs, cards);
          final inbox = _buildInboxColumn();
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 6,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: composer,
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  flex: 5,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: inbox,
                  ),
                ),
              ],
            );
          }
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                composer,
                const SizedBox(height: 16),
                inbox,
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildComposerColumn(
    SharedPreferencesProvider prefs,
    List<CardSave> cards,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: ExpansionTile(
            initiallyExpanded: _tokenController.text.trim().isEmpty,
            leading: const Icon(Icons.key),
            title: const Text('GitHub 私有中转配置'),
            subtitle: Text(_repoController.text.trim().isEmpty
                ? defaultAntigravityBridgeRepo
                : _repoController.text.trim()),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              TextField(
                controller: _repoController,
                decoration: const InputDecoration(
                  labelText: '中转仓库 (owner/repo)',
                  hintText: defaultAntigravityBridgeRepo,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _tokenController,
                obscureText: _obscureToken,
                decoration: InputDecoration(
                  labelText: 'GitHub Fine-grained Token (仅保存本机)',
                  hintText: 'github_pat_...',
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureToken ? Icons.visibility : Icons.visibility_off,
                    ),
                    onPressed: () =>
                        setState(() => _obscureToken = !_obscureToken),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _testConnection,
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('保存并测试连接'),
                  ),
                  const SizedBox(width: 12),
                  if (_statusMessage != null)
                    Expanded(
                      child: Text(
                        _statusMessage!,
                        style: Theme.of(context).textTheme.bodySmall,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '发送卡片 / 任务给 Antigravity',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _titleController,
                  decoration: const InputDecoration(
                    labelText: '标题（可选，留空自动生成）',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _noteController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: '给 Antigravity 的说明 / 需求',
                    hintText: '例如：帮我分析这张卡的扇区数据结构，或排查连接问题',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '附带已保存卡片 (${_selectedCardIds.length}/${cards.length})',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    if (cards.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          setState(() {
                            if (_selectedCardIds.length == cards.length) {
                              _selectedCardIds.clear();
                            } else {
                              _selectedCardIds
                                ..clear()
                                ..addAll(cards.map((c) => c.id));
                            }
                          });
                        },
                        child: Text(_selectedCardIds.length == cards.length
                            ? '取消全选'
                            : '全选'),
                      ),
                  ],
                ),
                if (cards.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '本地暂无已保存卡片（可先去「读卡 / 卡片管理」保存，或直接发纯文字任务）',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final card in cards)
                        FilterChip(
                          label: Text('${card.name} (${card.uid})'),
                          selected: _selectedCardIds.contains(card.id),
                          onSelected: (selected) {
                            setState(() {
                              if (selected) {
                                _selectedCardIds.add(card.id);
                              } else {
                                _selectedCardIds.remove(card.id);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _includeDebugLogs,
                  onChanged: (v) =>
                      setState(() => _includeDebugLogs = v ?? false),
                  title: const Text('附带最近 100 行调试日志'),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : () => _sendToAntigravity(cards),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send),
                  label: const Text('一键发送到 duo-agent-bridge'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInboxColumn() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '中转收件箱 / 回复 (${_issues.length})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                TextButton.icon(
                  onPressed: _loadingIssues ? null : _refreshIssues,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('刷新'),
                ),
              ],
            ),
            const Divider(),
            if (_issues.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  _tokenController.text.trim().isEmpty
                      ? '先在左侧配置 Token 即可同步收件箱'
                      : '暂无打开的中转 Issue',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else
              for (final issue in _issues)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 16,
                    child: Text('#${issue.number}',
                        style: const TextStyle(fontSize: 11)),
                  ),
                  title: Text(
                    issue.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${issue.labels.join(" · ")}  ·  ${issue.commentsCount} 条回复  ·  ${issue.updatedAt}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openIssueDetail(issue),
                ),
          ],
        ),
      ),
    );
  }
}

class _IssueDetailSheet extends StatefulWidget {
  final AntigravityBridgeClient client;
  final BridgeIssueSummary issue;

  const _IssueDetailSheet({
    required this.client,
    required this.issue,
  });

  @override
  State<_IssueDetailSheet> createState() => _IssueDetailSheetState();
}

class _IssueDetailSheetState extends State<_IssueDetailSheet> {
  final TextEditingController _replyController = TextEditingController();
  List<BridgeIssueComment> _comments = const [];
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadComments();
  }

  @override
  void dispose() {
    _replyController.dispose();
    super.dispose();
  }

  Future<void> _loadComments() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.client.listComments(widget.issue.number);
      if (mounted) setState(() => _comments = list);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendReply() async {
    final text = _replyController.text.trim();
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      await widget.client.postComment(
        issueNumber: widget.issue.number,
        body: text,
      );
      _replyController.clear();
      await _loadComments();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('回复失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scrollController) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 12,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '#${widget.issue.number} ${widget.issue.title}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  onPressed: _loadComments,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const Divider(),
            Expanded(
              child: ListView(
                controller: scrollController,
                children: [
                  SelectableText(
                    widget.issue.body.isEmpty ? '(无正文)' : widget.issue.body,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '回复 (${_comments.length})',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  if (_loading)
                    const Center(child: CircularProgressIndicator())
                  else if (_error != null)
                    Text('加载失败：$_error')
                  else if (_comments.isEmpty)
                    Text(
                      '暂无回复。切回 Antigravity 让我读取 #${widget.issue.number} 后点右上角刷新。',
                      style: Theme.of(context).textTheme.bodySmall,
                    )
                  else
                    for (final c in _comments)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    c.author,
                                    style:
                                        Theme.of(context).textTheme.labelMedium,
                                  ),
                                  IconButton(
                                    tooltip: '复制全文',
                                    iconSize: 18,
                                    onPressed: () {
                                      Clipboard.setData(
                                          ClipboardData(text: c.body));
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(content: Text('已复制回复内容')),
                                      );
                                    },
                                    icon: const Icon(Icons.copy),
                                  ),
                                ],
                              ),
                              SelectableText(c.body),
                            ],
                          ),
                        ),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _replyController,
                    decoration: const InputDecoration(
                      hintText: '补充说明或继续追问...',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _sending ? null : _sendReply,
                  child: _sending
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('发送'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
