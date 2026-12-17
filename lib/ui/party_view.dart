/// Party mode page (Wave 5): host or join a LAN room, one-handed
/// controls, member list, permissions, shared queue and chat.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../data/party/party_controller.dart';
import '../domain/party.dart';
import 'app.dart' show isArabicLocale;
import 'control_wheel.dart' show ThumbBackButton;

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

String partySyncLabel(PartySyncState state, {required bool arabic}) {
  return switch (state) {
    PartySyncState.idle => _tr(arabic, 'No track playing', 'لا يوجد مقطع'),
    PartySyncState.inSync => _tr(arabic, 'In sync', 'متزامن'),
    PartySyncState.catchingUp => _tr(arabic, 'Catching up…', 'جارٍ اللحاق…'),
    PartySyncState.pausedLocally => _tr(
      arabic,
      'Paused on this device',
      'متوقف على هذا الجهاز',
    ),
    PartySyncState.unavailable => _tr(
      arabic,
      'Track not on this device',
      'المقطع غير موجود هنا',
    ),
  };
}

Color _syncColor(PartySyncState state, ColorScheme scheme) {
  return switch (state) {
    PartySyncState.inSync => Colors.green,
    PartySyncState.catchingUp => Colors.orange,
    PartySyncState.unavailable => scheme.error,
    PartySyncState.pausedLocally => scheme.outline,
    PartySyncState.idle => scheme.outline,
  };
}

class PartyView extends ConsumerStatefulWidget {
  const PartyView({super.key});

  @override
  ConsumerState<PartyView> createState() => _PartyViewState();
}

class _PartyViewState extends ConsumerState<PartyView> {
  late final TextEditingController _nameController;
  final TextEditingController _roomController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _chatController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final party = ref.read(partyControllerProvider);
    _nameController = TextEditingController(text: party.deviceName);
    _roomController.text = 'Sonata party';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _roomController.dispose();
    _addressController.dispose();
    _chatController.dispose();
    super.dispose();
  }

  Future<void> _startHost(PartyController party) async {
    party.deviceName = _nameController.text.trim().isEmpty
        ? 'Sonata'
        : _nameController.text.trim();
    await party.startHost(
      roomName: _roomController.text.trim(),
      hostName: party.deviceName,
    );
  }

  Future<void> _join(PartyController party, String address) async {
    party.deviceName = _nameController.text.trim().isEmpty
        ? 'Sonata'
        : _nameController.text.trim();
    await party.joinRoom(address: address, name: party.deviceName);
  }

  Future<void> _copyAddress(PartyController party) async {
    final address = party.hostAddress;
    final port = party.hostPort;
    if (address == null || port == null) return;
    await Clipboard.setData(ClipboardData(text: '$address:$port'));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(_tr(_arabic, 'Address copied', 'تم نسخ العنوان')),
        ),
      );
  }

  bool _arabic = false;

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    _arabic = arabic;
    final party = ref.watch(partyControllerProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_tr(arabic, 'Party', 'الحفلة')),
        actions: [
          if (party.inParty)
            IconButton(
              tooltip: _tr(arabic, 'Leave party', 'مغادرة الحفلة'),
              onPressed: party.leaveParty,
              icon: const Icon(Icons.logout_rounded),
            ),
        ],
      ),
      body: Stack(
        children: [
          AnimatedBuilder(
            animation: party,
            builder: (context, _) {
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
                children: [
                  if (party.error != null) _banner(theme, party.error!, true),
                  if (party.statusMessage != null)
                    _banner(theme, party.statusMessage!, false),
                  if (party.isIdle) ..._idleChildren(context, party),
                  if (party.isHosting) ..._hostChildren(context, party),
                  if (party.isGuest) ..._guestChildren(context, party),
                ],
              );
            },
          ),
          const ThumbBackButton(),
        ],
      ),
    );
  }

  Widget _banner(ThemeData theme, String text, bool isError) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isError
            ? theme.colorScheme.errorContainer
            : theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.info_outline,
            color: isError
                ? theme.colorScheme.onErrorContainer
                : theme.colorScheme.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: isError
                    ? theme.colorScheme.onErrorContainer
                    : theme.colorScheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _idleChildren(BuildContext context, PartyController party) {
    final arabic = _arabic;
    final theme = Theme.of(context);
    return [
      TextField(
        controller: _nameController,
        maxLength: PartyLimits.maxNameLength,
        decoration: InputDecoration(
          labelText: _tr(arabic, 'Your name', 'اسمك'),
          prefixIcon: const Icon(Icons.person_outline),
        ),
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _tr(arabic, 'Host a party', 'استضافة حفلة'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                _tr(
                  arabic,
                  'Share this device\'s queue. Friends on the same Wi-Fi join with the address shown here; audio plays locally on every device.',
                  'شارك قائمة الانتظار من هذا الجهاز. ينضم الأصدقاء على نفس شبكة الواي فاي عبر العنوان الظاهر هنا، ويعمل الصوت محليًا على كل جهاز.',
                ),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _roomController,
                maxLength: PartyLimits.maxRoomNameLength,
                decoration: InputDecoration(
                  labelText: _tr(arabic, 'Room name', 'اسم الغرفة'),
                  prefixIcon: const Icon(Icons.meeting_room_outlined),
                ),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(48, 52)),
                onPressed: party.busy ? null : () => _startHost(party),
                icon: party.busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.podcasts_rounded),
                label: Text(_tr(arabic, 'Start hosting', 'بدء الاستضافة')),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _tr(arabic, 'Join a party', 'الانضمام إلى حفلة'),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: _tr(arabic, 'Scan Wi-Fi', 'فحص الواي فاي'),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: party.discovering
                        ? null
                        : () => party.scanRooms(),
                    icon: party.discovering
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.wifi_find_rounded),
                  ),
                ],
              ),
              Text(
                _tr(
                  arabic,
                  'Scan finds rooms on this Wi-Fi. You can also enter the host address by hand.',
                  'يبحث الفحص عن الغرف على نفس الشبكة، ويمكنك أيضًا إدخال عنوان المضيف يدويًا.',
                ),
                style: theme.textTheme.bodySmall,
              ),
              if (party.discoveredRooms.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (final room in party.discoveredRooms)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.groups_rounded),
                    title: Text(room.roomName),
                    subtitle: Text(
                      '${room.hostName} · ${room.address}:${room.port}',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: party.busy
                        ? null
                        : () => _join(party, '${room.address}:${room.port}'),
                  ),
              ],
              const SizedBox(height: 8),
              TextField(
                controller: _addressController,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: _tr(arabic, 'Host address', 'عنوان المضيف'),
                  hintText: '192.168.1.20:$kPartyDefaultPort',
                  prefixIcon: const Icon(Icons.link_rounded),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(minimumSize: const Size(48, 52)),
                onPressed: party.busy
                    ? null
                    : () => _join(party, _addressController.text),
                icon: const Icon(Icons.login_rounded),
                label: Text(_tr(arabic, 'Join party', 'انضمام')),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  List<Widget> _hostChildren(BuildContext context, PartyController party) {
    final arabic = _arabic;
    final theme = Theme.of(context);
    final state = party.state!;
    final address = party.hostAddress ?? '...';
    final port = party.hostPort ?? kPartyDefaultPort;
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(state.roomName, style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(Icons.wifi_rounded),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SelectableText(
                      '$address:$port',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: _tr(arabic, 'Copy address', 'نسخ العنوان'),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () => _copyAddress(party),
                    icon: const Icon(Icons.copy_rounded),
                  ),
                ],
              ),
              Text(
                _tr(
                  arabic,
                  'Friends on the same Wi-Fi join with this address.',
                  'ينضم الأصدقاء على نفس شبكة الواي فاي بهذا العنوان.',
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      _syncCard(party, theme, arabic),
      _membersCard(party, theme, arabic),
      _permissionsCard(party, state, theme, arabic),
      _queueCard(party, state, theme, arabic),
      _chatCard(party, state, theme, arabic),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 52),
          foregroundColor: theme.colorScheme.error,
        ),
        onPressed: party.leaveParty,
        icon: const Icon(Icons.stop_circle_outlined),
        label: Text(_tr(arabic, 'End party', 'إنهاء الحفلة')),
      ),
    ];
  }

  List<Widget> _guestChildren(BuildContext context, PartyController party) {
    final arabic = _arabic;
    final theme = Theme.of(context);
    final state = party.state!;
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                state.roomName.isEmpty
                    ? _tr(arabic, 'Connecting…', 'جارٍ الاتصال…')
                    : state.roomName,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                '${party.hostAddress ?? ''}:${party.hostPort ?? kPartyDefaultPort}',
                style: theme.textTheme.bodySmall,
              ),
              if (state.isLoading) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
                const SizedBox(height: 4),
                Text(
                  _tr(arabic, 'Receiving the queue…', 'جارٍ استلام القائمة…'),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
      _syncCard(party, theme, arabic),
      _membersCard(party, theme, arabic),
      _queueCard(party, state, theme, arabic),
      if (party.canChat) _chatCard(party, state, theme, arabic),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 52),
          foregroundColor: theme.colorScheme.error,
        ),
        onPressed: party.leaveParty,
        icon: const Icon(Icons.logout_rounded),
        label: Text(_tr(arabic, 'Leave party', 'مغادرة الحفلة')),
      ),
    ];
  }

  Widget _syncCard(PartyController party, ThemeData theme, bool arabic) {
    final state = party.syncState;
    final isHost = party.isHosting;
    final shown = isHost ? PartySyncState.inSync : state;
    return Card(
      child: ListTile(
        leading: Icon(
          isHost ? Icons.cast_connected_rounded : Icons.sync_rounded,
          color: _syncColor(shown, theme.colorScheme),
        ),
        title: Text(
          isHost
              ? _tr(arabic, 'You are hosting', 'أنت المضيف')
              : partySyncLabel(state, arabic: arabic),
        ),
        subtitle: Text(
          isHost
              ? _tr(
                  arabic,
                  'Playback on every device follows your player.',
                  'يتبع التشغيل على كل الأجهزة مشغّلك.',
                )
              : _tr(
                  arabic,
                  'Playback stays locked to the host timeline.',
                  'يبقى التشغيل متزامنًا مع خط زمن المضيف.',
                ),
          style: theme.textTheme.bodySmall,
        ),
      ),
    );
  }

  Widget _membersCard(PartyController party, ThemeData theme, bool arabic) {
    final state = party.state!;
    final members = state.members.values.toList()
      ..sort((a, b) => a.n.compareTo(b.n));
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                '${_tr(arabic, 'Members', 'الأعضاء')} (${members.length})',
                style: theme.textTheme.titleMedium,
              ),
            ),
            for (final m in members)
              ListTile(
                dense: true,
                leading: Icon(
                  m.role == PartyRole.host
                      ? Icons.star_rounded
                      : m.role == PartyRole.admin
                      ? Icons.shield_rounded
                      : Icons.person_rounded,
                ),
                title: Text(
                  '${m.name}'
                  '${m.n == state.selfN ? _tr(arabic, ' (you)', ' (أنت)') : ''}',
                ),
                subtitle: Text(
                  '${m.role.name} · '
                  '${m.listening ? _tr(arabic, 'listening', 'يستمع') : _tr(arabic, 'remote control', 'تحكم عن بعد')}',
                ),
                trailing:
                    party.canManage &&
                        m.n != state.selfN &&
                        m.role != PartyRole.host
                    ? PopupMenuButton<String>(
                        tooltip: _tr(arabic, 'Member options', 'خيارات العضو'),
                        onSelected: (value) {
                          if (value == 'admin') {
                            party.setRole(m.n, PartyRole.admin);
                          } else if (value == 'guest') {
                            party.setRole(m.n, PartyRole.guest);
                          } else if (value == 'kick') {
                            party.kick(m.n);
                          }
                        },
                        itemBuilder: (context) => [
                          if (m.role == PartyRole.guest)
                            PopupMenuItem(
                              value: 'admin',
                              child: Text(
                                _tr(arabic, 'Make admin', 'ترقية إلى مشرف'),
                              ),
                            ),
                          if (m.role == PartyRole.admin)
                            PopupMenuItem(
                              value: 'guest',
                              child: Text(
                                _tr(arabic, 'Make guest', 'إرجاع إلى ضيف'),
                              ),
                            ),
                          PopupMenuItem(
                            value: 'kick',
                            child: Text(_tr(arabic, 'Remove', 'إزالة')),
                          ),
                        ],
                        icon: const Icon(Icons.more_vert_rounded),
                      )
                    : null,
              ),
          ],
        ),
      ),
    );
  }

  Widget _permissionsCard(
    PartyController party,
    PartyState state,
    ThemeData theme,
    bool arabic,
  ) {
    final perms = state.perms;
    Widget sw(
      String title,
      String subtitle,
      bool value,
      PartyPermissions Function(bool) f,
    ) {
      return SwitchListTile(
        dense: true,
        title: Text(title),
        subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
        value: value,
        onChanged: (v) => party.setPermissions(f(v)),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                _tr(arabic, 'Guest permissions', 'صلاحيات الضيوف'),
                style: theme.textTheme.titleMedium,
              ),
            ),
            sw(
              _tr(arabic, 'Control playback', 'التحكم في التشغيل'),
              _tr(
                arabic,
                'Play, pause, seek and skip from any device',
                'تشغيل وإيقاف وتقديم وتخطي من أي جهاز',
              ),
              perms.control,
              (v) => perms.copyWith(control: v),
            ),
            sw(
              _tr(arabic, 'Add to queue', 'الإضافة إلى القائمة'),
              _tr(
                arabic,
                'Guests can add tracks and edit their own entries',
                'يمكن للضيوف إضافة مقاطع وتعديل إضافاتهم',
              ),
              perms.add,
              (v) => perms.copyWith(add: v),
            ),
            sw(
              _tr(arabic, 'Edit any entry', 'تعديل أي عنصر'),
              _tr(
                arabic,
                'Guests can remove or reorder anyone\'s tracks',
                'يمكن للضيوف حذف أو ترتيب مقاطع الآخرين',
              ),
              perms.edit,
              (v) => perms.copyWith(edit: v),
            ),
            sw(
              _tr(arabic, 'Chat', 'الدردشة'),
              _tr(
                arabic,
                'Guests can send messages to the room',
                'يمكن للضيوف إرسال رسائل إلى الغرفة',
              ),
              perms.chat,
              (v) => perms.copyWith(chat: v),
            ),
          ],
        ),
      ),
    );
  }

  Widget _queueCard(
    PartyController party,
    PartyState state,
    ThemeData theme,
    bool arabic,
  ) {
    final entries = state.entries;
    final me = state.selfMember;
    final shown = entries.take(60).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_tr(arabic, 'Party queue', 'قائمة الحفلة')} (${entries.length})',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (party.canAdd) ...[
                    IconButton(
                      tooltip: _tr(
                        arabic,
                        'Add current track',
                        'إضافة المقطع الحالي',
                      ),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: party.addCurrentTrack,
                      icon: const Icon(Icons.playlist_add_rounded),
                    ),
                    IconButton(
                      tooltip: _tr(
                        arabic,
                        'Add current queue',
                        'إضافة القائمة الحالية',
                      ),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: party.addCurrentQueue,
                      icon: const Icon(Icons.queue_music_rounded),
                    ),
                  ],
                ],
              ),
            ),
            if (party.isHosting)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextButton.icon(
                  onPressed: party.syncQueueToParty,
                  icon: const Icon(Icons.sync_rounded),
                  label: Text(
                    _tr(
                      arabic,
                      'Sync my current queue',
                      'مزامنة قائمتي الحالية',
                    ),
                  ),
                ),
              ),
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text(
                  _tr(
                    arabic,
                    'The party queue is empty. Add the current track or queue.',
                    'قائمة الحفلة فارغة. أضف المقطع أو القائمة الحالية.',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            for (final e in shown)
              ListTile(
                dense: true,
                selected: e.id == state.anchor.entryId,
                leading: Icon(
                  e.id == state.anchor.entryId
                      ? Icons.graphic_eq_rounded
                      : Icons.music_note_rounded,
                ),
                title: Text(
                  e.title.isEmpty
                      ? _tr(arabic, 'Unknown track', 'مقطع غير معروف')
                      : e.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${e.artist} · '
                  '${state.members[e.by]?.name ?? _tr(arabic, 'Guest', 'ضيف')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: party.canControl ? () => party.skipToEntry(e.id) : null,
                trailing:
                    (party.isHosting ||
                        (me != null && state.canEditEntry(me, e)))
                    ? IconButton(
                        tooltip: _tr(
                          arabic,
                          'Remove from queue',
                          'إزالة من القائمة',
                        ),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: () => party.removeEntry(e.id),
                        icon: const Icon(Icons.close_rounded),
                      )
                    : null,
              ),
            if (entries.length > shown.length)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  _tr(
                    arabic,
                    '+${entries.length - shown.length} more tracks',
                    '+${entries.length - shown.length} مقاطع أخرى',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _chatCard(
    PartyController party,
    PartyState state,
    ThemeData theme,
    bool arabic,
  ) {
    final messages = state.chat;
    final shown = messages.length > 40
        ? messages.sublist(messages.length - 40)
        : messages;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _tr(arabic, 'Room chat', 'دردشة الغرفة'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (shown.isEmpty)
              Text(
                _tr(arabic, 'No messages yet.', 'لا توجد رسائل بعد.'),
                style: theme.textTheme.bodySmall,
              ),
            for (final m in shown)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: RichText(
                  text: TextSpan(
                    style: theme.textTheme.bodyMedium,
                    children: [
                      TextSpan(
                        text: '${m.name}: ',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      TextSpan(text: m.text),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            if (party.canChat)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _chatController,
                      maxLength: PartyLimits.maxChatLength,
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: _tr(
                          arabic,
                          'Message the room',
                          'راسل الغرفة',
                        ),
                      ),
                      onSubmitted: (v) {
                        party.sendChat(v);
                        _chatController.clear();
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: _tr(arabic, 'Send', 'إرسال'),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () {
                      party.sendChat(_chatController.text);
                      _chatController.clear();
                    },
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              )
            else
              Text(
                _tr(
                  arabic,
                  'The host disabled chat in this party.',
                  'عطّل المضيف الدردشة في هذه الحفلة.',
                ),
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }
}
