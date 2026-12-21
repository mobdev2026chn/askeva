import 'package:askeva_app/api/dto.dart';
import 'package:askeva_app/api/ticket_web_rules.dart';
import 'package:flutter_test/flutter_test.dart';

// Sheet 4 ticketing bugs 090–115: the app lists, counts, offers and
// validates tickets as the web app (my.askeva.io) does.

TicketDto _t(String id, String status, {bool spam = false, bool star = false, String mobile = '', String dept = '', String agent = ''}) => TicketDto(
      dbId: 'db$id',
      id: id,
      customer: 'Cust $id',
      mobile: mobile,
      agent: agent,
      department: dept,
      subject: 'Subject $id',
      priority: 'Low',
      status: status,
      isSpam: spam,
      isStarred: star,
    );

TemplateDto _tpl(String name, {String category = 'MARKETING', String header = 'text', String sub = '', DateTime? at}) => TemplateDto(
      id: name,
      name: name,
      message: 'hi',
      headerType: header,
      subType: sub,
      category: category,
      variables: const [],
      createdAt: at,
    );

Map<String, dynamic> _agent(String name, List<String> depts, {String? email, bool ticketing = true}) => {
      'username': name,
      'email': email ?? '$name@x.com',
      'agentType': {'ticketing': ticketing},
      'config': {
        'ticketing': {'department': depts.first, 'departments': depts},
      },
    };

void main() {
  group('TicketDto reads tickets as the web does', () {
    test('department comes from department_field, company from companyName', () {
      final t = TicketDto.fromJson({'_id': '1', 'department_field': 'Billing', 'department': 'Old', 'companyName': 'Acme', 'status': 'Assigned'});
      expect(t.department, 'Billing');
      expect(t.company, 'Acme');
    });

    test('status keeps its value, only the spelling of Complete changes', () {
      String s(String raw) => TicketDto.fromJson({'status': raw}).status;
      expect(s('Completed'), 'Complete');
      expect(s('complete'), 'Complete');
      expect(s('Awaiting Customer Response'), 'Awaiting Customer Response');
      expect(s('Reopened'), 'Reopened');
      expect(s('Escalated'), 'Escalated');
      expect(TicketDto.fromJson({}).status, 'Assigned');
    });
  });

  group('093/094/112 tabs, counts and Kanban', () {
    final tickets = [
      _t('1', 'Assigned'),
      _t('2', 'Complete', star: true),
      _t('3', 'In Progress', spam: true),
      _t('4', 'Assigned', spam: true, star: true),
      _t('5', 'Completed'),
    ];

    test('tab counts', () {
      final c = ticketTabCounts(tickets);
      expect((c.open, c.all, c.starred, c.spam), (1, 3, 2, 2));
    });

    test('tab lists; Kanban Open also shows Complete', () {
      expect(ticketsForTab(tickets, TicketTab.open).map((t) => t.id), ['1']);
      expect(ticketsForTab(tickets, TicketTab.open, kanban: true).map((t) => t.id), ['1', '2', '5']);
      expect(ticketsForTab(tickets, TicketTab.all).map((t) => t.id), ['1', '2', '5']);
      expect(ticketsForTab(tickets, TicketTab.spam).map((t) => t.id), ['3', '4']);
      expect(ticketsForTab(tickets, TicketTab.feedback), isEmpty);
    });

    test('Kanban groups by the exact status and leaves spam out of the Assigned count', () {
      final groups = ticketKanbanGroups(ticketsForTab(tickets, TicketTab.open, kanban: true));
      expect(groups.keys, kTicketKanbanColumns);
      expect(groups['Assigned']!.map((t) => t.id), ['1']);
      expect(groups['Complete']!.map((t) => t.id), ['2']);
    });

    test('Kanban moves the web refuses', () {
      expect(kanbanMoveError('Complete', 'In Progress'), 'Completed tickets can only be moved to Reopened.');
      expect(kanbanMoveError('In Progress', 'Reopened'), 'Reopen can be only accepted from completed tickets.');
      expect(kanbanMoveError('In Progress', 'Assigned'), 'You cannot change the status back to Assigned.');
      expect(kanbanMoveError('Assigned', 'Pending'), 'You cannot change the status Pending, it is an automation process');
      expect(kanbanMoveError('Complete', 'Reopened'), isNull);
      expect(kanbanMoveError('Assigned', 'In Progress'), isNull);
    });
  });

  group('091/100 status choices', () {
    test('Complete only reopens; others move forward', () {
      expect(ticketStatusChoices('Complete'), ['Reopened']);
      expect(ticketStatusChoices('Closed'), ['Reopened']);
      expect(ticketStatusChoices('Assigned'), ['Awaiting Customer Response', 'In Progress', 'Complete']);
    });

    test('bulk update', () {
      expect(bulkStatusChoices([_t('1', 'Complete'), _t('2', 'Completed')]), ['Reopened']);
      expect(bulkStatusChoices([_t('1', 'Complete'), _t('2', 'Assigned')]), ['In Progress', 'Awaiting Customer Response', 'Complete']);
    });

    test('bulk update lists each mobile once', () {
      final list = [_t('1', 'Assigned', mobile: '919'), _t('2', 'Assigned', mobile: '919 '), _t('3', 'Assigned', mobile: '918'), _t('4', 'Assigned')];
      expect(uniqueTicketMobiles(list), ['919', '918']);
    });
  });

  group('092 search and filter options', () {
    final t = _t('TK-42', 'In Progress', mobile: '9198765', agent: 'Ravi', dept: 'Sales');

    test('search covers the web fields', () {
      for (final q in ['cust tk', 'subject', 'tk-42', 'ravi', '98765', 'low', 'progress', '']) {
        expect(ticketMatchesSearch(t, q), isTrue, reason: q);
      }
      expect(ticketMatchesSearch(t, 'zzz'), isFalse);
    });

    test('department and agent options come from the tickets', () {
      final list = [t, _t('2', 'Assigned', dept: 'Billing', agent: 'Asha'), _t('3', 'Assigned', dept: 'Sales', agent: '')];
      expect(ticketDepartmentOptions(list), ['Billing', 'Sales']);
      expect(ticketAgentOptions(list), ['Asha', 'Ravi']);
    });
  });

  group('096/115 create form', () {
    test('fields come from the configuration, defaults otherwise', () {
      expect(ticketingFieldsOf({}).map((f) => f['fieldKey']), ['department_field', 'description', 'subject', 'document']);
      final cfg = {
        'data': {
          'ticketingFields': [
            {'fieldKey': 'department_field', 'fieldName': 'Team'},
            {'fieldKey': 'subject', 'fieldName': 'Subject'},
            {'fieldKey': 'orderNo', 'fieldName': 'Order No', 'fieldType': 'text'},
            {'fieldKey': 'hidden', 'fieldName': 'Hidden', 'displayInForm': false},
            {'fieldKey': 'priority', 'fieldName': 'Priority'},
          ],
        },
      };
      final fields = ticketingFieldsOf(cfg);
      expect(fields.length, 5);
      expect(ticketFormExtraFields(fields).map((f) => f['fieldKey']), ['subject', 'orderNo']);
    });

    test('field options as text', () {
      expect(ticketFieldOptions({'options': ['A', ' ', 'B']}), ['A', 'B']);
      expect(ticketFieldOptions({'options': [{'label': 'L'}, {'value': 'V'}]}), ['L', 'V']);
      expect(ticketFieldOptions({}), isEmpty);
    });

    final agents = [
      _agent('ravi', ['Sales', 'Support']),
      _agent('asha', ['Billing']),
      _agent('off', ['Sales'], ticketing: false),
      {'username': 'nocfg', 'email': 'n@x.com', 'agentType': {'ticketing': true}},
    ];

    test('departments: ticketing agents’ departments that have an active SLA', () {
      final sla = activeSlaDepartments([
        {'department': 'Sales', 'active': true},
        {'department': 'Billing', 'active': false},
        {'department': 'Support', 'active': true},
        {'department': 'Sales', 'active': true},
      ]);
      expect(sla, ['Sales', 'Support']);
      expect(createTicketDepartments(agents, sla, role: 'client'), ['Sales', 'Support']);
      expect(createTicketDepartments(agents, ['Billing'], role: 'agent', email: 'ravi@x.com'), isEmpty);
      expect(createTicketDepartments(agents, ['Billing'], role: 'agent', email: 'ASHA@x.com'), ['Billing']);
    });

    test('Assign To lists the department’s ticketing agents', () {
      expect(ticketAgentsForDepartment(agents, 'Sales', role: 'admin').map(agentUsername), ['ravi']);
      expect(ticketAgentsForDepartment(agents, 'Billing', role: 'agent', email: 'ravi@x.com'), isEmpty);
      expect(isTicketingAgent(agents[3]), isFalse);
    });
  });

  group('103 Send Template picker', () {
    final list = [
      _tpl('promo_old', at: DateTime(2026, 1, 1)),
      _tpl('promo_new', header: 'image', at: DateTime(2026, 5, 1)),
      _tpl('otp', category: 'AUTHENTICATION'),
      _tpl('invoice', category: 'UTILITY', header: 'document'),
      _tpl('cards', sub: 'carousel'),
      _tpl('shop', sub: 'catalog'),
    ];

    test('tabs, media and search, newest first', () {
      expect(ticketTemplatePickerList(list, tab: 'Marketing', media: 'All').map((t) => t.name).take(2), ['promo_new', 'promo_old']);
      expect(ticketTemplatePickerList(list, tab: 'Marketing', media: 'Image').map((t) => t.name), ['promo_new']);
      expect(ticketTemplatePickerList(list, tab: 'Utility', media: 'File').map((t) => t.name), ['invoice']);
      expect(ticketTemplatePickerList(list, tab: 'Authentication', media: 'All').map((t) => t.name), ['otp']);
      expect(ticketTemplatePickerList(list, tab: 'Marketing', media: 'All', query: 'OLD').map((t) => t.name), ['promo_old']);
      expect(ticketTemplatePickerList(list, tab: 'Utility', media: 'Video'), isEmpty);
    });

    test('carousel and catalog templates can’t be sent from a ticket', () {
      expect(templateSendableFromTicket(list[0]), isTrue);
      expect(templateSendableFromTicket(list[4]), isFalse);
      expect(templateSendableFromTicket(list[5]), isFalse);
    });
  });

  group('105/107 Ticket Notes', () {
    test('file rules', () {
      expect(ticketNoteFileError('image', 'a.PNG', 1024), isNull);
      expect(ticketNoteFileError('image', 'a.pdf', 1024), startsWith('Invalid file type. Allowed: jpg,jpeg'));
      expect(ticketNoteFileError('image', 'big.jpg', 6 * 1024 * 1024), 'big.jpg exceeds 5MB limit');
      expect(ticketNoteFileError('video', 'v.mp4', 49 * 1024 * 1024), isNull);
      expect(ticketNoteFileError('document', 'd.docx', 11 * 1024 * 1024), 'd.docx exceeds 10MB limit');
      expect(ticketNoteFileError('text', 'x', 0), isNull);
    });

    test('note bodies as the web sends them', () {
      expect(ticketNoteBody('text', text: ' hello '), {'type': 'text', 'content': 'hello'});
      expect(ticketNoteBody('audio', url: 'u', recorded: true), {'type': 'audio', 'audioData': 'u', 'audioSource': 'record'});
      final up = ticketNoteBody('audio', url: 'u', fileName: 'a.mp3', size: 9, mime: 'audio/mpeg');
      expect(up['audioSource'], 'upload');
      expect(up['mediaData'], [
        {'name': 'a.mp3', 'type': 'audio/mpeg', 'size': 9, 'url': 'u'},
      ]);
      expect(ticketNoteBody('image', url: 'i', fileName: 'p.png', size: 3, mime: 'image/png'), {
        'type': 'image',
        'mediaData': [
          {'name': 'p.png', 'type': 'image/png', 'size': 3, 'url': 'i'},
        ],
      });
    });
  });

  group('106 reply box text', () {
    test('video note fills description, else content, else title', () {
      expect(videoNoteReplyText({'title': 'T', 'description': 'D', 'videoUrl': 'http://v'}), 'D');
      expect(videoNoteReplyText({'title': 'T', 'content': 'C'}), 'C');
      expect(videoNoteReplyText({'title': 'T'}), 'T');
      expect(videoNoteReplyText({'videoUrl': 'http://v'}), '');
    });

    test('quick reply text', () {
      expect(quickReplyText({'title': 'T', 'message': 'M'}), 'M');
      expect(quickReplyText({'title': 'T'}), 'T');
    });
  });

  group('099/114 SLA', () {
    final policies = [
      {'department': 'Sales', 'active': true, 'highResolutionTime': 2, 'highResolutionTimeUnit': 'hours', 'highFirstResponseTime': 30, 'highFirstResponseTimeUnit': 'minutes'},
    ];
    final now = DateTime.utc(2026, 6, 1, 12);

    test('policy by department, any case', () {
      expect(slaPolicyForDepartment(policies, 'sales'), policies.first);
      expect(slaPolicyForDepartment(policies, 'HR'), isNull);
      expect(slaPolicyForDepartment(policies, ''), isNull);
    });

    test('targets from tracking first, then the policy for the priority', () {
      expect(slaTargetText({'slaTracking': {'resolutionTime': 3, 'resolutionTimeUnit': 'days'}}, null, firstResponse: false), '3 days');
      expect(slaTargetText({'priority': 'High'}, policies.first, firstResponse: false), '2 hours');
      expect(slaTargetText({'priority': 'High'}, policies.first, firstResponse: true), '30 minutes');
      expect(slaTargetText({'priority': 'Low'}, policies.first, firstResponse: true), isNull);
      expect(slaResolutionDuration({'priority': 'high'}, policies.first), const Duration(hours: 2));
    });

    test('time left: paused balance, due date, or from creation', () {
      expect(slaRemaining({'slaTracking': {'isTimerPaused': true, 'remainingBalanceTime': 5000}, 'dueDate': '2026-06-01T13:00:00Z'}, null, now), const Duration(seconds: 5));
      expect(slaRemaining({'dueDate': '2026-06-01T13:00:00Z'}, null, now), const Duration(hours: 1));
      expect(slaRemaining({'dueDate': '2026-06-01T11:00:00Z'}, null, now), const Duration(hours: -1));
      expect(
        slaRemaining({'priority': 'High', 'status': 'In Progress', 'createdDate': '2026-06-01T11:30:00Z', 'slaTracking': {'accumulatedPausedTime': 600000}}, policies.first, now),
        const Duration(minutes: 100),
      );
      expect(slaRemaining({'priority': 'Low'}, policies.first, now), isNull);
    });

    test('first response state', () {
      expect(firstResponseState({'slaTracking': {'firstResponseBreachedAt': 'x', 'firstResponseTime': 30}}, null, const [], now)?.status, 'missed');
      expect(firstResponseState({'slaTracking': {'firstResponseDue': '2026-06-01T12:30:00Z', 'firstResponseMet': true}}, null, const [], now)?.status, 'achieved');

      final pending = firstResponseState({'createdDate': '2026-06-01T11:50:00Z', 'slaTracking': {'firstResponseDue': '2026-06-01T12:20:00Z', 'firstResponseTime': 30}}, null, const [], now);
      expect(pending?.status, 'pending');
      expect(pending?.remaining, const Duration(minutes: 20));
      expect(pending?.target, '30 minutes');

      final ticket = {'createdDate': '2026-06-01T11:50:00Z', 'slaTracking': {'firstResponseDue': '2026-06-01T12:20:00Z'}};
      Map<String, dynamic> log(String at, String to) => {'action': 'STATUS_CHANGED', 'timestamp': at, 'details': {'newStatus': to}};
      expect(firstResponseState(ticket, null, [log('2026-06-01T11:55:00Z', 'In Progress')], now)?.status, 'achieved');
      expect(firstResponseState(ticket, null, [log('2026-06-01T11:55:00Z', 'Awaiting Customer Response')], now)?.status, 'pending');

      final noDue = firstResponseState({'priority': 'High', 'createdDate': '2026-06-01T11:00:00Z'}, policies.first, const [], now);
      expect(noDue?.status, 'missed');
      expect(noDue?.target, '30 minutes');
      expect(firstResponseState({}, null, const [], now), isNull);
    });

    test('countdown clock', () {
      final c = slaClock(const Duration(days: 1, hours: 2, minutes: 3, seconds: 4));
      expect((c.days, c.hours, c.mins, c.secs), ('01', '02', '03', '04'));
      final z = slaClock(const Duration(seconds: -5));
      expect((z.days, z.hours, z.mins, z.secs), ('00', '00', '00', '00'));
    });
  });
}
