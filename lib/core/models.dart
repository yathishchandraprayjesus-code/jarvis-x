import 'dart:convert';

enum VoicePhase { idle, listening, thinking, speaking, error }

enum MessagingPolicy { askUntrusted, autoSendAuthorized, alwaysAsk }

extension MessagingPolicyWire on MessagingPolicy {
  String get wire => name;

  String get label => switch (this) {
        MessagingPolicy.askUntrusted => 'Auto for trusted contacts',
        MessagingPolicy.autoSendAuthorized => 'Auto-send after header check',
        MessagingPolicy.alwaysAsk => 'Always confirm before sending',
      };

  static MessagingPolicy fromWire(String? raw) {
    for (final p in MessagingPolicy.values) {
      if (p.name == raw) return p;
    }
    return MessagingPolicy.askUntrusted;
  }
}

enum TaskStatus {
  queued,
  planning,
  running,
  waiting,
  paused,
  verifying,
  completed,
  failed,
  cancelled,
}

enum DeviceResource { screen, mic, audio, network }

enum TaskPriority { high, normal, low }

extension TaskPriorityWeight on TaskPriority {
  int get weight => switch (this) {
        TaskPriority.high => 3,
        TaskPriority.normal => 2,
        TaskPriority.low => 1,
      };

  static TaskPriority fromWire(String? raw) {
    final lower = (raw ?? '').toLowerCase();
    for (final p in TaskPriority.values) {
      if (p.name == lower) return p;
    }
    return TaskPriority.normal;
  }
}

extension TaskStatusWire on TaskStatus {
  String get wire => name.toUpperCase();

  bool get isTerminal =>
      this == TaskStatus.completed ||
      this == TaskStatus.failed ||
      this == TaskStatus.cancelled;

  bool get isWorking =>
      this == TaskStatus.planning ||
      this == TaskStatus.running ||
      this == TaskStatus.verifying;

  bool get isActive =>
      this == TaskStatus.queued ||
      this == TaskStatus.planning ||
      this == TaskStatus.running ||
      this == TaskStatus.waiting ||
      this == TaskStatus.paused ||
      this == TaskStatus.verifying;

  static TaskStatus fromWire(String? raw) {
    final upper = (raw ?? '').toUpperCase();
    for (final s in TaskStatus.values) {
      if (s.wire == upper) return s;
    }
    return TaskStatus.queued;
  }
}

class AssistantTask {
  const AssistantTask({
    required this.id,
    required this.title,
    required this.status,
    required this.assignedAgent,
    this.summary = '',
    this.progress = 0.0,
    this.stepLabel = '',
    this.resource,
    this.priority = TaskPriority.normal,
    this.dependsOn = const [],
    this.retryCount = 0,
    this.maxRetries = 1,
    this.recoveryKey,
    this.recoveryPayload = const {},
    this.dedupeKey,
    this.waitingForPermission,
    this.requiresApproval = false,
    this.approved = false,
    this.policyCategory = 'CATEGORY_A_ROUTINE',
    this.verificationNote = '',
    this.errorMessage = '',
    this.externalWorkflowTool,
    this.workflowStartedAtMs,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String title;
  final TaskStatus status;
  final String assignedAgent;
  final String summary;
  final double progress;
  final String stepLabel;
  final DeviceResource? resource;
  final TaskPriority priority;
  final List<String> dependsOn;
  final int retryCount;
  final int maxRetries;
  final String? recoveryKey;
  final Map<String, dynamic> recoveryPayload;
  final String? dedupeKey;
  final String? waitingForPermission;
  final bool requiresApproval;
  final bool approved;
  final String policyCategory;
  final String verificationNote;
  final String errorMessage;
  final String? externalWorkflowTool;
  final int? workflowStartedAtMs;
  final String? createdAt;
  final String? updatedAt;

  AssistantTask copyWith({
    String? title,
    TaskStatus? status,
    String? assignedAgent,
    String? summary,
    double? progress,
    String? stepLabel,
    DeviceResource? resource,
    TaskPriority? priority,
    List<String>? dependsOn,
    int? retryCount,
    int? maxRetries,
    String? recoveryKey,
    Map<String, dynamic>? recoveryPayload,
    String? dedupeKey,
    String? waitingForPermission,
    bool clearWaitingPermission = false,
    bool? requiresApproval,
    bool? approved,
    String? policyCategory,
    String? verificationNote,
    String? errorMessage,
    String? externalWorkflowTool,
    int? workflowStartedAtMs,
    String? updatedAt,
  }) {
    return AssistantTask(
      id: id,
      title: title ?? this.title,
      status: status ?? this.status,
      assignedAgent: assignedAgent ?? this.assignedAgent,
      summary: summary ?? this.summary,
      progress: progress ?? this.progress,
      stepLabel: stepLabel ?? this.stepLabel,
      resource: resource ?? this.resource,
      priority: priority ?? this.priority,
      dependsOn: dependsOn ?? this.dependsOn,
      retryCount: retryCount ?? this.retryCount,
      maxRetries: maxRetries ?? this.maxRetries,
      recoveryKey: recoveryKey ?? this.recoveryKey,
      recoveryPayload: recoveryPayload ?? this.recoveryPayload,
      dedupeKey: dedupeKey ?? this.dedupeKey,
      waitingForPermission: clearWaitingPermission ? null : (waitingForPermission ?? this.waitingForPermission),
      requiresApproval: requiresApproval ?? this.requiresApproval,
      approved: approved ?? this.approved,
      policyCategory: policyCategory ?? this.policyCategory,
      verificationNote: verificationNote ?? this.verificationNote,
      errorMessage: errorMessage ?? this.errorMessage,
      externalWorkflowTool: externalWorkflowTool ?? this.externalWorkflowTool,
      workflowStartedAtMs: workflowStartedAtMs ?? this.workflowStartedAtMs,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toDbMap() {
    final checkpoint = <String, dynamic>{
      'progress': progress,
      'step_label': stepLabel,
      'priority': priority.name,
      if (dependsOn.isNotEmpty) 'depends_on': dependsOn,
      'retry_count': retryCount,
      'max_retries': maxRetries,
      if (recoveryKey != null) 'recovery_key': recoveryKey,
      if (recoveryPayload.isNotEmpty) 'recovery_payload': recoveryPayload,
      if (dedupeKey != null) 'dedupe_key': dedupeKey,
      if (waitingForPermission != null) 'waiting_for_permission': waitingForPermission,
      if (resource != null) 'resource': resource!.name,
      if (errorMessage.isNotEmpty) 'error_message': errorMessage,
      if (externalWorkflowTool != null) 'external_tool': externalWorkflowTool,
      if (workflowStartedAtMs != null) 'started_at_ms': workflowStartedAtMs,
    };
    return {
      'id': id,
      'title': title,
      'status': status.wire,
      'assigned_agent': assignedAgent,
      'summary': summary,
      'requires_approval': requiresApproval,
      'approved': approved,
      'policy_category': policyCategory,
      'verification_note': verificationNote,
      'checkpoint_json': jsonEncode(checkpoint),
    };
  }

  factory AssistantTask.fromDbMap(Map<Object?, Object?> map) {
    Map<String, dynamic> cp = {};
    final rawCp = map['checkpoint_json']?.toString() ?? '{}';
    try {
      final decoded = jsonDecode(rawCp);
      if (decoded is Map<String, dynamic>) cp = decoded;
    } catch (_) {}

    final resName = cp['resource']?.toString();
    DeviceResource? res;
    if (resName != null) {
      for (final r in DeviceResource.values) {
        if (r.name == resName) res = r;
      }
    }

    final rawDeps = cp['depends_on'];
    final deps = rawDeps is List ? rawDeps.map((e) => e.toString()).toList() : const <String>[];
    final rawPayload = cp['recovery_payload'];
    final recPayload = rawPayload is Map
        ? rawPayload.map((k, v) => MapEntry(k.toString(), v))
        : const <String, dynamic>{};

    return AssistantTask(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? 'Task',
      status: TaskStatusWire.fromWire(map['status']?.toString()),
      assignedAgent: map['assigned_agent']?.toString() ?? 'orchestrator',
      summary: map['summary']?.toString() ?? '',
      progress: (cp['progress'] as num?)?.toDouble() ?? 0.0,
      stepLabel: cp['step_label']?.toString() ?? '',
      resource: res,
      priority: TaskPriorityWeight.fromWire(cp['priority']?.toString()),
      dependsOn: deps,
      retryCount: (cp['retry_count'] as num?)?.toInt() ?? 0,
      maxRetries: (cp['max_retries'] as num?)?.toInt() ?? 1,
      recoveryKey: cp['recovery_key']?.toString(),
      recoveryPayload: recPayload,
      dedupeKey: cp['dedupe_key']?.toString(),
      waitingForPermission: cp['waiting_for_permission']?.toString(),
      requiresApproval: map['requires_approval'] == true || map['requires_approval'] == 1,
      approved: map['approved'] == true || map['approved'] == 1,
      policyCategory: map['policy_category']?.toString() ?? 'CATEGORY_A_ROUTINE',
      verificationNote: map['verification_note']?.toString() ?? '',
      errorMessage: cp['error_message']?.toString() ?? '',
      externalWorkflowTool: cp['external_tool']?.toString(),
      workflowStartedAtMs: (cp['started_at_ms'] as num?)?.toInt(),
      createdAt: map['created_at']?.toString(),
      updatedAt: map['updated_at']?.toString(),
    );
  }
}

class ApprovalRequest {
  const ApprovalRequest({
    required this.id,
    required this.taskId,
    required this.title,
    required this.description,
    required this.actionType,
    required this.payload,
  });

  final String id;
  final String taskId;
  final String title;
  final String description;
  final String actionType;
  final Map<String, dynamic> payload;
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.createdAt,
    this.statusBadge,
    this.approval,
    this.approvalDecision,
    this.verifyExportSinceMs,
  });

  final String id;
  final String role; // 'user' | 'assistant'
  final String content;
  final String createdAt;
  final String? statusBadge;
  final ApprovalRequest? approval;
  final String? approvalDecision; // null | 'approved' | 'cancelled'
  final int? verifyExportSinceMs;

  ChatMessage copyWith({
    String? statusBadge,
    String? approvalDecision,
  }) {
    return ChatMessage(
      id: id,
      role: role,
      content: content,
      createdAt: createdAt,
      statusBadge: statusBadge ?? this.statusBadge,
      approval: approval,
      approvalDecision: approvalDecision ?? this.approvalDecision,
      verifyExportSinceMs: verifyExportSinceMs,
    );
  }
}

class PermissionItem {
  const PermissionItem({
    required this.key,
    required this.title,
    required this.description,
    required this.state,
    required this.dismissed,
    this.bucket = '',
    this.settingsHint = '',
    this.canAutoPrompt = true,
  });

  final String key;
  final String title;
  final String description;
  final String state;
  final bool dismissed;
  final String bucket; // 'granted' | 'missing' | 'restricted'
  final String settingsHint;
  final bool canAutoPrompt;

  bool get isReady =>
      state == 'GRANTED' || state == 'ENABLED_BOUND' || state == 'ACTIVE';

  bool get isPartial => state == 'PARTIAL_GRANTED';

  bool get isRebindNeeded => state == 'ENABLED_NOT_BOUND';

  bool get isPermanentlyDenied => state == 'PERMANENTLY_DENIED';

  String get effectiveBucket {
    if (bucket.isNotEmpty) return bucket;
    if (isReady) return 'granted';
    if (isPartial || isRebindNeeded || isPermanentlyDenied || state == 'OPTIMIZED') {
      return 'restricted';
    }
    return 'missing';
  }

  String get displayStatus {
    return switch (state) {
      'GRANTED' => 'Allowed',
      'PARTIAL_GRANTED' => 'Partial',
      'ENABLED_BOUND' => 'Active',
      'ENABLED_NOT_BOUND' => 'Re-toggle',
      'ACTIVE' => 'Sharing',
      'SESSION_CONSENT_REQUIRED' => 'Tap to share',
      'PERMANENTLY_DENIED' => 'Open Settings',
      'OPTIMIZED' => 'Restricted',
      'DISABLED' => 'Off',
      _ => 'Needs setup',
    };
  }

  factory PermissionItem.fromMap(Map<Object?, Object?> map) {
    return PermissionItem(
      key: map['key']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      description: map['description']?.toString() ?? '',
      state: map['state']?.toString() ?? 'DENIED_CAN_ASK',
      dismissed: map['dismissed'] == true,
      bucket: map['bucket']?.toString() ?? '',
      settingsHint: map['settings_hint']?.toString() ?? '',
      canAutoPrompt: map['can_auto_prompt'] != false,
    );
  }
}

class VoiceStatus {
  const VoiceStatus({
    this.phase = VoicePhase.idle,
    this.detail = '',
    this.locale = 'en-IN',
    this.speechRate = 1.0,
    this.recognizerAvailable = false,
    this.recognizerPackage = '',
    this.ttsReady = false,
    this.ttsTeluguStatus = 'NOT_INITIALIZED',
    this.ttsEnglishIndiaStatus = 'NOT_INITIALIZED',
    this.micGranted = false,
    this.inCall = false,
    this.audioLevel = 0.0,
    this.partialText = '',
  });

  final VoicePhase phase;
  final String detail;
  final String locale;
  final double speechRate;
  final bool recognizerAvailable;
  final String recognizerPackage;
  final bool ttsReady;
  final String ttsTeluguStatus;
  final String ttsEnglishIndiaStatus;
  final bool micGranted;
  final bool inCall;
  final double audioLevel;
  final String partialText;

  static VoicePhase parsePhase(String? raw) {
    return switch ((raw ?? '').toUpperCase()) {
      'LISTENING' => VoicePhase.listening,
      'THINKING' => VoicePhase.thinking,
      'SPEAKING' => VoicePhase.speaking,
      'ERROR' => VoicePhase.error,
      _ => VoicePhase.idle,
    };
  }

  VoiceStatus copyWith({
    VoicePhase? phase,
    String? detail,
    String? locale,
    double? speechRate,
    bool? recognizerAvailable,
    String? recognizerPackage,
    bool? ttsReady,
    String? ttsTeluguStatus,
    String? ttsEnglishIndiaStatus,
    bool? micGranted,
    bool? inCall,
    double? audioLevel,
    String? partialText,
  }) {
    return VoiceStatus(
      phase: phase ?? this.phase,
      detail: detail ?? this.detail,
      locale: locale ?? this.locale,
      speechRate: speechRate ?? this.speechRate,
      recognizerAvailable: recognizerAvailable ?? this.recognizerAvailable,
      recognizerPackage: recognizerPackage ?? this.recognizerPackage,
      ttsReady: ttsReady ?? this.ttsReady,
      ttsTeluguStatus: ttsTeluguStatus ?? this.ttsTeluguStatus,
      ttsEnglishIndiaStatus: ttsEnglishIndiaStatus ?? this.ttsEnglishIndiaStatus,
      micGranted: micGranted ?? this.micGranted,
      inCall: inCall ?? this.inCall,
      audioLevel: audioLevel ?? this.audioLevel,
      partialText: partialText ?? this.partialText,
    );
  }

  factory VoiceStatus.fromMap(Map<Object?, Object?> map, {VoiceStatus? previous}) {
    final prev = previous ?? const VoiceStatus();
    return prev.copyWith(
      phase: map.containsKey('state') ? parsePhase(map['state']?.toString()) : null,
      detail: map['detail']?.toString(),
      locale: map['locale']?.toString(),
      speechRate: (map['speech_rate'] as num?)?.toDouble(),
      recognizerAvailable: map['recognizer_available'] as bool?,
      recognizerPackage: map['recognizer_package']?.toString(),
      ttsReady: map['tts_ready'] as bool?,
      ttsTeluguStatus: map['tts_telugu_status']?.toString(),
      ttsEnglishIndiaStatus: map['tts_english_india_status']?.toString(),
      micGranted: map['mic_granted'] as bool?,
      inCall: map['in_call'] as bool?,
    );
  }
}

class ScreenVisionStatus {
  const ScreenVisionStatus({
    this.active = false,
    this.paused = false,
    this.width = 0,
    this.height = 0,
    this.hasCachedFrame = false,
    this.detail = 'Off',
  });

  final bool active;
  final bool paused;
  final int width;
  final int height;
  final bool hasCachedFrame;
  final String detail;

  factory ScreenVisionStatus.fromMap(Map<Object?, Object?> map) {
    return ScreenVisionStatus(
      active: map['active'] == true,
      paused: map['paused'] == true,
      width: (map['width'] as num?)?.toInt() ?? 0,
      height: (map['height'] as num?)?.toInt() ?? 0,
      hasCachedFrame: map['has_cached_frame'] == true,
      detail: map['detail']?.toString() ?? 'Off',
    );
  }
}

class AiConfigStatus {
  const AiConfigStatus({
    this.configured = false,
    this.mode = 'unconfigured',
    this.model = 'gemini-3.5-flash-lite',
  });

  final bool configured;
  final String mode; // 'backend' | 'device_keystore' | 'unconfigured'
  final String model;
}
