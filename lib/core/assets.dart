/// Bundled SVG asset paths (ported from the Mynt Plus design set).
class Assets {
  Assets._();

  static const search = 'assets/icon/search.svg';
  static const bell = 'assets/icon/bell.svg';
  static const download = 'assets/icon/download.svg';
  static const claim = 'assets/icon/claim.svg';

  // Bottom-navigation glyphs (custom line set).
  static const navDashboard = 'assets/icon/nav_dashboard.svg';
  static const navTickets = 'assets/icon/nav_tickets.svg';
  static const navTasks = 'assets/icon/nav_tasks.svg';
  static const navInbox = 'assets/icon/nav_inbox.svg';
  static const navMore = 'assets/icon/nav_more.svg';

  // Menu ("More" tab) tile glyphs (custom line set).
  static const menuInbox = 'assets/icon/menu_inbox.svg';
  static const menuReports = 'assets/icon/menu_reports.svg';
  static const menuKnowledge = 'assets/icon/menu_knowledge.svg';
  static const menuCanned = 'assets/icon/menu_canned.svg';
  static const menuAgents = 'assets/icon/menu_agents.svg';

  // Ticket/task detail â‹®-menu action glyphs (custom line set).
  static const actStatus = 'assets/icon/action_status.svg';
  static const actMark = 'assets/icon/action_mark.svg';
  static const actAssign = 'assets/icon/action_assign.svg';
  static const actClaim = 'assets/icon/claim.svg';
  static const actRelease = 'assets/icon/action_release.svg';
  static const actOwner = 'assets/icon/action_owner.svg';
  static const actTransfer = 'assets/icon/action_transfer.svg';
  static const actPriority = 'assets/icon/action_priority.svg';
  static const actTopic = 'assets/icon/action_topic.svg';
  static const actDuedate = 'assets/icon/action_duedate.svg';
  static const actCollaborators = 'assets/icon/action_collaborators.svg';
  static const actDelete = 'assets/icon/action_delete.svg';
  static const actEdit = 'assets/icon/action_edit.svg';
  static const actTag = 'assets/icon/action_tag.svg';
  static const actRefer = 'assets/icon/action_refer.svg';
  static const actLink = 'assets/icon/action_link.svg';
  static const actMerge = 'assets/icon/action_merge.svg';
  static const actBan = 'assets/icon/action_ban.svg';
  static const actClose = 'assets/icon/action_close.svg';
  static const actReopen = 'assets/icon/action_reopen.svg';

  // Profile screen row-action glyphs (custom line set).
  static const profileAvailable = 'assets/icon/profile_available.svg';
  static const profileEdit = 'assets/icon/profile_edit.svg';
  static const profilePassword = 'assets/icon/profile_password.svg';
  static const profileAvatar = 'assets/icon/profile_avatar.svg';

  static const myntLogo = 'assets/brand/mynt_logo.svg';
  static const zebuLogo = 'assets/brand/zebu_logo.svg';

  /// The Desk by Zebu app icon (same art as the launcher icon,
  /// assets/icon/app_icon.png), shown on splash via `SvgPicture.string`.
  /// Kept inline in Dart rather than as an asset file so changes to it can
  /// ship as a Shorebird patch (patches carry Dart code, not assets).
  static const appIconSvg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 320">
  <rect width="320" height="320" rx="72" fill="#0037B7"/>
  <rect x="61" y="96.5" width="198" height="127" rx="20" fill="#FFFFFF"/>
  <circle cx="61" cy="160" r="20" fill="#0037B7"/>
  <circle cx="259" cy="160" r="20" fill="#0037B7"/>
  <polyline points="122,164.5 148,190.5 203,135.5" fill="none" stroke="#0037B7"
            stroke-width="17" stroke-linecap="round" stroke-linejoin="round"/>
</svg>''';
}
