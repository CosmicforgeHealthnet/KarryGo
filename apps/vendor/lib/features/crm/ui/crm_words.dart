import 'crm_design.dart';

/// Plain words for every customer field, choice and server reason, so no
/// code like CONSENT_UNKNOWN ever reaches the screen.

String crmFieldLabel(String key, CrmArea area) => switch (key) {
  'name' =>
    area == CrmArea.tags
        ? 'Label name'
        : area == CrmArea.segments
        ? 'Group name'
        : 'Name',
  'description' =>
    area == CrmArea.tasks || area == CrmArea.corporateTasks
        ? 'Details'
        : 'Description',
  'subject' => 'Subject',
  'note' => 'Note',
  'type' => 'How you were in touch',
  'direction' => 'Who reached out',
  'outcome' => 'Outcome',
  'visibility' => 'Who can see this',
  'occurred_at' => 'When',
  'title' => 'What needs doing',
  'priority' => 'Priority',
  'due_at' => 'Due',
  'assigned_staff_ref' => 'Who will do it',
  'account_manager_staff_ref' => 'Account manager',
  'customer_profile_ref' => 'Customer',
  'contact_ref' => 'Contact',
  'location_ref' => 'Location',
  'cost_center_ref' => 'Cost centre',
  'source_interaction_ref' => 'From note',
  'branch_ref' => 'Branch',
  'organization_name' => 'Company name',
  'display_name' => area == CrmArea.corporates ? 'Short name' : 'Name',
  'organization_type' => 'Type of organisation',
  'scope_mode' => 'Which branches serve them',
  'relationship_started_at' => 'Customer since',
  'external_organization_ref' => 'Your reference',
  'corporate_customer_code' => 'Customer code',
  'relationship_role' => 'Their role',
  'is_primary_contact' => 'Main contact',
  'location_code' => 'Short code',
  'location_type' => 'Type of place',
  'address_line1' => 'Address',
  'address_line2' => 'Address line 2',
  'city' => 'City',
  'state_region' => 'State',
  'postal_code' => 'Postcode',
  'country_code' => 'Country',
  'timezone' => 'Time zone',
  'external_location_ref' || 'external_reference' => 'Your reference',
  'code' => 'Code',
  'membership_role' => 'Their role',
  'segment_type' => 'How customers join',
  'status' => area == CrmArea.program ? 'Rewards' : 'Status',
  'points_name_singular' => 'One point is called',
  'points_name_plural' => 'Many points are called',
  'expiry_policy' => 'Points expire',
  'expiry_days' => 'Expire after (days)',
  'minimum_redemption_points' => 'Fewest points a customer can spend',
  'redemption_increment_points' => 'Points are spent in steps of',
  'manual_adjustment_limit' => 'Most points staff can add at once',
  'correction_reason' => 'Why you are correcting it',
  'reason' => 'Reason',
  'change_reason' => 'Reason for the change',
  _ => crmLabel(key),
};

/// One short line under a field, only where it helps.
String? crmFieldHint(String key, CrmArea area) => switch (key) {
  'note' => 'What was said or agreed.',
  'visibility' => 'Choose a branch to keep it to that team.',
  'due_at' => 'You will see it in Follow-ups on this day.',
  'display_name' =>
    area == CrmArea.corporates
        ? 'What your team calls them, e.g. "Zenith Lekki".'
        : null,
  'scope_mode' => 'Pick branches if only some of them deliver to this company.',
  'location_code' => 'A few letters your team will recognise, e.g. HQ.',
  'code' => 'A short code used on invoices, e.g. OPS.',
  'segment_type' =>
    'Picked by hand stays as you set it. Automatic updates itself from rules.',
  'points_name_singular' => 'Most businesses keep "point".',
  'minimum_redemption_points' => 'Customers need at least this many to spend.',
  'manual_adjustment_limit' =>
    'Stops big mistakes when staff add points by hand.',
  'correction_reason' => 'The original note is kept in its history.',
  'is_primary_contact' => 'The person you call first.',
  _ => null,
};

const _choiceWords = <String, String>{
  // How you were in touch.
  'NOTE': 'Note',
  'PHONE_CALL': 'Phone call',
  'IN_PERSON': 'In person',
  'EMAIL': 'Email',
  'SMS': 'Text message',
  'IN_APP': 'In-app chat',
  'SOCIAL': 'Social media',
  'SALES_FOLLOW_UP': 'Sales follow-up',
  'SERVICE_FOLLOW_UP': 'Service follow-up',
  'FEEDBACK': 'Feedback',
  'ACCOUNT_REVIEW': 'Account review',
  'OTHER': 'Other',
  // Who reached out.
  'INBOUND': 'They contacted us',
  'OUTBOUND': 'We contacted them',
  'INTERNAL': 'Team note only',
  'NOT_APPLICABLE': 'Doesn’t apply',
  // Outcome.
  'NONE': 'No outcome yet',
  'SUCCESSFUL': 'Went well',
  'NO_RESPONSE': 'No response',
  'FOLLOW_UP_REQUIRED': 'Needs a follow-up',
  'RESOLVED': 'Sorted',
  'UNRESOLVED': 'Not sorted',
  'CUSTOMER_DECLINED': 'Customer said no',
  'VENDOR_DECLINED': 'We said no',
  'ESCALATED': 'Passed to a manager',
  'CANCELLED': 'Cancelled',
  // Priority.
  'LOW': 'Low',
  'NORMAL': 'Normal',
  'HIGH': 'High',
  'URGENT': 'Urgent',
  // Roles.
  'PRIMARY_CONTACT': 'Main contact',
  'PROCUREMENT': 'Buying',
  'OPERATIONS': 'Operations',
  'FINANCE': 'Finance',
  'MANAGEMENT': 'Management',
  'ADMINISTRATION': 'Admin',
  'TECHNICAL': 'Technical',
  'MEMBER': 'Member',
  'MANAGER': 'Manager',
  'APPROVER': 'Approves orders',
  'REQUESTER': 'Places orders',
  // Places.
  'HEADQUARTERS': 'Head office',
  'OFFICE': 'Office',
  'BRANCH': 'Branch',
  'STORE': 'Store',
  'WAREHOUSE': 'Warehouse',
  'SITE': 'Site',
  'CAMPUS': 'Campus',
  // Organisations.
  'COMPANY': 'Company',
  'INSTITUTION': 'Institution',
  'SCHOOL': 'School',
  'HOSPITAL': 'Hospital',
  'HOTEL': 'Hotel',
  'RESTAURANT': 'Restaurant',
  'RETAILER': 'Shop',
  'NGO': 'Charity or NGO',
  'ASSOCIATION': 'Association',
  'GOVERNMENT': 'Government',
  // Groups and loyalty.
  'STATIC': 'Picked by hand',
  'DYNAMIC': 'Automatic',
  'NEVER': 'Never',
  'FIXED_DAYS': 'After a number of days',
};

/// Plain words for one choice in a form or on a page.
String crmChoice(Object? value, {String? key, CrmArea? area}) {
  final v = '${value ?? ''}';
  if (key == 'visibility') {
    return v == 'BRANCH' ? 'Only this branch' : 'Everyone in the business';
  }
  if (key == 'scope_mode' || key == 'scope_type') {
    return v == 'BRANCH_SET' || v == 'BRANCH'
        ? 'Selected branches'
        : 'All branches';
  }
  if (key == 'status' && area == CrmArea.program) {
    return switch (v) {
      'ACTIVE' => 'On',
      'PAUSED' => 'Paused',
      _ => 'Off',
    };
  }
  return _choiceWords[v] ?? crmLabel(v);
}

Map<String, String> crmChoices(String key, CrmArea area) => {
  for (final k in crmEnums(key, area).keys)
    k: crmChoice(k, key: key, area: area),
};

/// Why a marketing channel is or isn't allowed.
String crmConsentReason(Object? reason) => switch ('$reason') {
  'CONSENT_ALLOWED' => 'They agreed to get offers',
  'CONSENT_DENIED' => 'They said no to offers',
  'CONSENT_UNKNOWN' => 'They haven’t chosen yet',
  'CONSENT_STALE' => 'Their choice needs refreshing',
  'CONSENT_SOURCE_UNAVAILABLE' => 'Can’t check right now',
  'PRIVACY_REDACTED' => 'Their details were removed',
  'PRIVACY_RESTRICTED' => 'They limited how their details are used',
  'PRIVACY_MARKETING_SUPPRESSED' => 'They asked not to get marketing',
  'PROFILE_MERGED' => 'Joined with another customer record',
  'PROFILE_ARCHIVED' => 'This customer is archived',
  _ => 'Not available',
};

String crmChannel(Object? channel) => switch ('$channel') {
  'EMAIL' => 'Email',
  'SMS' => 'Text message',
  'PUSH' => 'App notifications',
  'IN_APP' => 'Inside the app',
  _ => crmLabel(channel),
};

/// What a privacy setting covers, in words a shop owner uses.
String crmPrivacyArea(Object? domain) => switch ('$domain') {
  'campaigns' => 'Campaigns',
  'commercial_projection' => 'Order totals',
  'consent' => 'Marketing permission',
  'corporate_contacts' => 'Business contacts',
  'customer_profile' => 'Customer profile',
  'identity_link' => 'Account link',
  'interactions' => 'Contact notes',
  'tasks' => 'Follow-ups',
  'loyalty' => 'Points',
  'segments' => 'Groups',
  'tags' => 'Labels',
  'intelligence' => 'Insights',
  'exports' => 'Downloads',
  _ => crmLabel(domain),
};

/// One plain sentence for an insight reason.
String? crmInsightReason(Object? code) => switch ('$code') {
  'RECENCY_STRONG' => 'Ordered recently',
  'RECENCY_WEAK' => 'Hasn’t ordered in a while',
  'FREQUENCY_STRONG' => 'Orders often',
  'FREQUENCY_WEAK' => 'Orders now and then',
  'MONETARY_STRONG' => 'Spends more than most',
  'MONETARY_WEAK' => 'Spends less than most',
  'ON_EXPECTED_CADENCE' => 'Ordering as usual',
  'RECENCY_INCREASED' => 'Longer gap than usual since the last order',
  'OVERDUE_VERSUS_CADENCE' => 'Later than usual for their next order',
  'SEVERELY_OVERDUE' => 'Much later than usual for their next order',
  'LONG_INACTIVITY' => 'No orders for a long time',
  'EXTENDED_INACTIVITY' => 'No orders for a very long time',
  'HIGH_HISTORICAL_ENGAGEMENT_LAPSED' => 'Used to order a lot, then stopped',
  'INSUFFICIENT_HISTORY' => 'Not enough orders yet to tell',
  'INSUFFICIENT_COHORT' => 'Not enough customers yet to compare',
  'SOURCE_NOT_AVAILABLE' => 'Order history isn’t ready yet',
  'SOURCE_STALE' => 'Waiting for the latest orders',
  'PRIVACY_SUPPRESSED' => 'Hidden for privacy',
  'MERGED_SOURCE' => 'Joined with another customer record',
  _ => null,
};

/// A points entry type in plain words.
String crmEntryType(Object? type) => switch ('$type') {
  'EARN' || 'ACCRUAL' || 'ORDER_EARN' => 'Earned from an order',
  'REDEEM' || 'REDEMPTION' => 'Spent',
  'ADJUSTMENT_CREDIT' => 'Added by staff',
  'ADJUSTMENT_DEBIT' => 'Removed by staff',
  'EXPIRY' || 'EXPIRE' => 'Expired',
  'REVERSAL' => 'Correction',
  _ => crmLabel(type),
};

/// A follow-up history step in plain words.
String crmTaskAction(Object? action) => switch ('$action'.toUpperCase()) {
  'CREATED' || 'CREATE' => 'Created',
  'STARTED' || 'START' => 'Started',
  'COMPLETED' || 'COMPLETE' => 'Marked as done',
  'CANCELLED' || 'CANCEL' => 'Cancelled',
  'REASSIGNED' || 'REASSIGN' => 'Handed to someone else',
  'UPDATED' || 'UPDATE' => 'Details changed',
  'REOPENED' || 'REOPEN' => 'Reopened',
  _ => crmLabel(action),
};

/// Status words for this area, and whether it needs attention (0 calm,
/// 1 amber, 2 red).
(String, int) crmStatus(Object? status, CrmArea area) =>
    switch ('${status ?? ''}') {
      'ACTIVE' => ('Active', 0),
      'OPEN' => ('To do', 0),
      'IN_PROGRESS' => ('In progress', 1),
      'COMPLETED' => ('Done', 0),
      'CANCELLED' => ('Cancelled', 0),
      'ARCHIVED' => ('Archived', 1),
      'DRAFT' => ('Not live yet', 1),
      'PROSPECT' => ('Prospect', 1),
      'ON_HOLD' => ('On hold', 1),
      'INACTIVE' => ('Inactive', 1),
      'PAUSED' => ('Paused', 1),
      'DISABLED' => ('Off', 1),
      _ => (crmLabel(status), 0),
    };
