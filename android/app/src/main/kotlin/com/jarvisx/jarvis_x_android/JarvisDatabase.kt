package com.jarvisx.jarvis_x_android

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/**
 * Owns jarvis_x_standalone.db preserving the exact 14-table schema and
 * migrated columns used by JARVIS X v1.0.0 (build 29).
 *
 * Uses WAL mode, parameterized queries only, and additive migrations so
 * existing user data is never wiped or altered destructively.
 */
class JarvisDatabase(context: Context) :
    SQLiteOpenHelper(context.applicationContext, DB_NAME, null, DB_VERSION) {

    private val appContext = context.applicationContext

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        db.enableWriteAheadLogging()
    }

    override fun onCreate(db: SQLiteDatabase) {
        TABLE_DDL.forEach { db.execSQL(it) }
        ensureAdditiveColumns(db)
    }

    override fun onOpen(db: SQLiteDatabase) {
        super.onOpen(db)
        // Guarantees tables and additive columns exist even when opening an
        // existing DB from an earlier build.
        TABLE_DDL.forEach { db.execSQL(it) }
        ensureAdditiveColumns(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        // Strictly additive migrations only — never DROP existing user tables.
        TABLE_DDL.forEach { db.execSQL(it) }
        ensureAdditiveColumns(db)
    }

    private fun ensureAdditiveColumns(db: SQLiteDatabase) {
        ensureColumn(db, "memories", "source_type", "TEXT NOT NULL DEFAULT 'user_fact'")
        ensureColumn(db, "memories", "confidence", "REAL NOT NULL DEFAULT 1.0")
        ensureColumn(db, "tasks", "policy_category", "TEXT NOT NULL DEFAULT 'CATEGORY_A_ROUTINE'")
        ensureColumn(db, "tasks", "verification_note", "TEXT NOT NULL DEFAULT ''")
        ensureColumn(db, "tasks", "checkpoint_json", "TEXT NOT NULL DEFAULT '{}'")
    }

    private fun ensureColumn(
        db: SQLiteDatabase,
        table: String,
        column: String,
        definition: String,
    ) {
        val existing = mutableSetOf<String>()
        db.rawQuery("PRAGMA table_info($table)", null).use { cursor ->
            val nameIdx = cursor.getColumnIndex("name")
            while (cursor.moveToNext()) {
                if (nameIdx >= 0) existing.add(cursor.getString(nameIdx))
            }
        }
        if (column !in existing) {
            db.execSQL("ALTER TABLE $table ADD COLUMN $column $definition")
        }
    }

    fun getSetting(key: String): String? {
        readableDatabase.rawQuery(
            "SELECT setting_value FROM app_settings WHERE setting_key = ? LIMIT 1",
            arrayOf(key),
        ).use { c ->
            return if (c.moveToFirst()) c.getString(0) else null
        }
    }

    fun putSetting(key: String, value: String) {
        val cv = ContentValues().apply {
            put("setting_key", key)
            put("setting_value", value)
            put("updated_at", utcNow())
        }
        writableDatabase.insertWithOnConflict("app_settings", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun ensureDefaultConversation(): String {
        readableDatabase.rawQuery(
            "SELECT id FROM conversations ORDER BY updated_at DESC LIMIT 1",
            null,
        ).use { c ->
            if (c.moveToFirst()) return c.getString(0)
        }
        val id = "conv_main"
        val now = utcNow()
        val cv = ContentValues().apply {
            put("id", id)
            put("title", "JARVIS X")
            put("created_at", now)
            put("updated_at", now)
        }
        writableDatabase.insertWithOnConflict("conversations", null, cv, SQLiteDatabase.CONFLICT_IGNORE)
        return id
    }

    fun insertMessage(conversationId: String, role: String, content: String): String {
        val id = "msg_${UUID.randomUUID()}"
        val now = utcNow()
        writableDatabase.beginTransaction()
        try {
            val cv = ContentValues().apply {
                put("id", id)
                put("conversation_id", conversationId)
                put("role", role)
                put("content", content)
                put("created_at", now)
            }
            writableDatabase.insertOrThrow("messages", null, cv)
            val convCv = ContentValues().apply { put("updated_at", now) }
            writableDatabase.update("conversations", convCv, "id = ?", arrayOf(conversationId))
            writableDatabase.setTransactionSuccessful()
        } finally {
            writableDatabase.endTransaction()
        }
        return id
    }

    fun listMessages(conversationId: String, limit: Int = 80): List<Map<String, Any?>> {
        val safeLimit = limit.coerceIn(1, 200)
        val rows = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(
            """
            SELECT id, conversation_id, role, content, created_at
            FROM messages
            WHERE conversation_id = ?
            ORDER BY created_at DESC
            LIMIT ?
            """.trimIndent(),
            arrayOf(conversationId, safeLimit.toString()),
        ).use { c ->
            while (c.moveToNext()) {
                rows.add(
                    mapOf(
                        "id" to c.getString(0),
                        "conversation_id" to c.getString(1),
                        "role" to c.getString(2),
                        "content" to c.getString(3),
                        "created_at" to c.getString(4),
                    )
                )
            }
        }
        return rows.reversed()
    }

    fun saveMemory(
        keyName: String,
        content: String,
        memoryType: String = "general",
        sourceType: String = "user_fact",
        confidence: Double = 1.0,
    ): String {
        val now = utcNow()
        val normalizedKey = keyName.trim().lowercase(Locale.ROOT)
        var memoryId = ""
        var nextVersion = 1
        writableDatabase.beginTransaction()
        try {
            readableDatabase.rawQuery(
                "SELECT id, version FROM memories WHERE LOWER(key_name) = ? LIMIT 1",
                arrayOf(normalizedKey),
            ).use { c ->
                if (c.moveToFirst()) {
                    memoryId = c.getString(0)
                    nextVersion = c.getInt(1) + 1
                }
            }
            if (memoryId.isEmpty()) {
                memoryId = "mem_${UUID.randomUUID()}"
                val cv = ContentValues().apply {
                    put("id", memoryId)
                    put("key_name", keyName.trim())
                    put("content", content.trim())
                    put("memory_type", memoryType)
                    put("version", 1)
                    put("source_type", sourceType)
                    put("confidence", confidence.coerceIn(0.0, 1.0))
                    put("created_at", now)
                    put("updated_at", now)
                }
                writableDatabase.insertOrThrow("memories", null, cv)
            } else {
                val cv = ContentValues().apply {
                    put("content", content.trim())
                    put("memory_type", memoryType)
                    put("version", nextVersion)
                    put("source_type", sourceType)
                    put("confidence", confidence.coerceIn(0.0, 1.0))
                    put("updated_at", now)
                }
                writableDatabase.update("memories", cv, "id = ?", arrayOf(memoryId))
            }
            val verCv = ContentValues().apply {
                put("memory_id", memoryId)
                put("version", nextVersion)
                put("content", content.trim())
                put("updated_at", now)
            }
            writableDatabase.insertOrThrow("memory_versions", null, verCv)
            writableDatabase.setTransactionSuccessful()
        } finally {
            writableDatabase.endTransaction()
        }
        return memoryId
    }

    fun searchMemories(query: String, limit: Int = 20): List<Map<String, Any?>> {
        val safeLimit = limit.coerceIn(1, 100)
        val trimmed = query.trim()
        val sql: String
        val args: Array<String>
        if (trimmed.isEmpty()) {
            sql = """
                SELECT id, key_name, content, memory_type, version, source_type, confidence, updated_at
                FROM memories
                ORDER BY updated_at DESC
                LIMIT ?
            """.trimIndent()
            args = arrayOf(safeLimit.toString())
        } else {
            val like = "%$trimmed%"
            sql = """
                SELECT id, key_name, content, memory_type, version, source_type, confidence, updated_at
                FROM memories
                WHERE key_name LIKE ? OR content LIKE ? OR memory_type LIKE ?
                ORDER BY updated_at DESC
                LIMIT ?
            """.trimIndent()
            args = arrayOf(like, like, like, safeLimit.toString())
        }
        val rows = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(sql, args).use { c ->
            while (c.moveToNext()) {
                rows.add(
                    mapOf(
                        "id" to c.getString(0),
                        "key_name" to c.getString(1),
                        "content" to c.getString(2),
                        "memory_type" to c.getString(3),
                        "version" to c.getInt(4),
                        "source_type" to c.getString(5),
                        "confidence" to c.getDouble(6),
                        "updated_at" to c.getString(7),
                    )
                )
            }
        }
        return rows
    }

    fun deleteMemory(id: String): Boolean {
        val count = writableDatabase.delete("memories", "id = ?", arrayOf(id))
        if (count > 0) {
            writableDatabase.delete("memory_versions", "memory_id = ?", arrayOf(id))
        }
        return count > 0
    }

    fun upsertTask(task: Map<String, Any?>): String {
        val id = (task["id"] as? String)?.takeIf { it.isNotBlank() } ?: "task_${UUID.randomUUID()}"
        val now = utcNow()
        val existingCreatedAt = readableDatabase.rawQuery(
            "SELECT created_at FROM tasks WHERE id = ? LIMIT 1",
            arrayOf(id),
        ).use { c -> if (c.moveToFirst()) c.getString(0) else null }

        val cv = ContentValues().apply {
            put("id", id)
            put("title", (task["title"] as? String) ?: "Task")
            put("status", (task["status"] as? String) ?: "QUEUED")
            put("assigned_agent", (task["assigned_agent"] as? String) ?: "orchestrator")
            put("summary", (task["summary"] as? String) ?: "")
            put("requires_approval", if (task["requires_approval"] == true) 1 else 0)
            put("approved", if (task["approved"] == true) 1 else 0)
            put("policy_category", (task["policy_category"] as? String) ?: "CATEGORY_A_ROUTINE")
            put("verification_note", (task["verification_note"] as? String) ?: "")
            put("checkpoint_json", (task["checkpoint_json"] as? String) ?: "{}")
            put("created_at", existingCreatedAt ?: now)
            put("updated_at", now)
        }
        writableDatabase.insertWithOnConflict("tasks", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
        return id
    }

    fun listTasks(limit: Int = 50): List<Map<String, Any?>> {
        val safeLimit = limit.coerceIn(1, 200)
        val rows = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(
            """
            SELECT id, title, status, assigned_agent, summary, requires_approval,
                   approved, policy_category, verification_note, checkpoint_json,
                   created_at, updated_at
            FROM tasks
            ORDER BY updated_at DESC
            LIMIT ?
            """.trimIndent(),
            arrayOf(safeLimit.toString()),
        ).use { c ->
            while (c.moveToNext()) {
                rows.add(
                    mapOf(
                        "id" to c.getString(0),
                        "title" to c.getString(1),
                        "status" to c.getString(2),
                        "assigned_agent" to c.getString(3),
                        "summary" to c.getString(4),
                        "requires_approval" to (c.getInt(5) == 1),
                        "approved" to (c.getInt(6) == 1),
                        "policy_category" to c.getString(7),
                        "verification_note" to c.getString(8),
                        "checkpoint_json" to c.getString(9),
                        "created_at" to c.getString(10),
                        "updated_at" to c.getString(11),
                    )
                )
            }
        }
        return rows
    }

    fun insertNotification(title: String, message: String, severity: String = "info"): String {
        val id = "notif_${UUID.randomUUID()}"
        val cv = ContentValues().apply {
            put("id", id)
            put("title", title.take(180))
            put("message", message.take(600))
            put("severity", severity)
            put("is_read", 0)
            put("created_at", utcNow())
        }
        writableDatabase.insertOrThrow("notifications", null, cv)
        // Bound stored notifications to latest 250 entries to prevent unbounded DB growth.
        writableDatabase.execSQL(
            """
            DELETE FROM notifications
            WHERE id NOT IN (
                SELECT id FROM notifications ORDER BY created_at DESC LIMIT 250
            )
            """.trimIndent()
        )
        return id
    }

    fun listNotifications(limit: Int = 30): List<Map<String, Any?>> {
        val safeLimit = limit.coerceIn(1, 100)
        val rows = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(
            """
            SELECT id, title, message, severity, is_read, created_at
            FROM notifications
            ORDER BY created_at DESC
            LIMIT ?
            """.trimIndent(),
            arrayOf(safeLimit.toString()),
        ).use { c ->
            while (c.moveToNext()) {
                rows.add(
                    mapOf(
                        "id" to c.getString(0),
                        "title" to c.getString(1),
                        "message" to c.getString(2),
                        "severity" to c.getString(3),
                        "is_read" to (c.getInt(4) == 1),
                        "created_at" to c.getString(5),
                    )
                )
            }
        }
        return rows
    }

    fun insertAuditLog(action: String, actor: String, detail: String) {
        val cv = ContentValues().apply {
            put("id", "audit_${UUID.randomUUID()}")
            put("action", action)
            put("actor", actor)
            put("detail", detail.take(1000))
            put("created_at", utcNow())
        }
        writableDatabase.insert("audit_logs", null, cv)
    }

    fun getStats(): Map<String, Any?> {
        val tables = listOf(
            "memories",
            "memory_versions",
            "conversations",
            "messages",
            "tasks",
            "approvals",
            "automations",
            "notifications",
            "app_settings",
            "audit_logs",
            "project_contexts",
            "website_monitors",
            "overnight_queues",
            "app_capabilities",
        )
        val counts = mutableMapOf<String, Int>()
        tables.forEach { table ->
            readableDatabase.rawQuery("SELECT COUNT(*) FROM $table", null).use { c ->
                counts[table] = if (c.moveToFirst()) c.getInt(0) else 0
            }
        }
        val dbFile: File = appContext.getDatabasePath(DB_NAME)
        return mapOf(
            "engine" to "android_sqlite",
            "db_name" to DB_NAME,
            "db_size_bytes" to if (dbFile.exists()) dbFile.length() else 0L,
            "counts" to counts,
        )
    }

    fun listWebsiteMonitors(): List<Map<String, Any?>> {
        val rows = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(
            "SELECT id, label, url, last_status, last_latency_ms, last_title, last_checked_at FROM website_monitors ORDER BY updated_at DESC",
            null,
        ).use { c ->
            while (c.moveToNext()) {
                rows.add(
                    mapOf(
                        "id" to c.getString(0),
                        "label" to c.getString(1),
                        "url" to c.getString(2),
                        "last_status" to if (c.isNull(3)) null else c.getInt(3),
                        "last_latency_ms" to if (c.isNull(4)) null else c.getInt(4),
                        "last_title" to c.getString(5),
                        "last_checked_at" to c.getString(6),
                    )
                )
            }
        }
        return rows
    }

    fun updateWebsiteMonitorResult(id: String, status: Int?, latencyMs: Int?, title: String?) {
        val now = utcNow()
        val cv = ContentValues().apply {
            if (status != null) put("last_status", status) else putNull("last_status")
            if (latencyMs != null) put("last_latency_ms", latencyMs) else putNull("last_latency_ms")
            if (title != null) put("last_title", title.take(200)) else putNull("last_title")
            put("last_checked_at", now)
            put("updated_at", now)
        }
        writableDatabase.update("website_monitors", cv, "id = ?", arrayOf(id))
    }

    fun upsertWebsiteMonitor(id: String, label: String, url: String): String {
        val safeId = id.ifBlank { "mon_${UUID.randomUUID()}" }
        val cv = ContentValues().apply {
            put("id", safeId)
            put("label", label.take(120))
            put("url", url.trim())
            put("updated_at", utcNow())
        }
        writableDatabase.insertWithOnConflict("website_monitors", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
        return safeId
    }

    fun upsertAppCapability(appKey: String, displayName: String, packageName: String, status: String) {
        val cv = ContentValues().apply {
            put("app_key", appKey)
            put("display_name", displayName)
            put("package_name", packageName)
            put("status", status)
            put("updated_at", utcNow())
        }
        writableDatabase.insertWithOnConflict("app_capabilities", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun listAppCapabilities(): List<Map<String, Any?>> {
        val rows = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(
            "SELECT app_key, display_name, package_name, status, updated_at FROM app_capabilities ORDER BY display_name ASC",
            null,
        ).use { c ->
            while (c.moveToNext()) {
                rows.add(
                    mapOf(
                        "app_key" to c.getString(0),
                        "display_name" to c.getString(1),
                        "package_name" to c.getString(2),
                        "status" to c.getString(3),
                        "updated_at" to c.getString(4),
                    )
                )
            }
        }
        return rows
    }

    fun upsertOvernightQueue(
        id: String,
        title: String,
        objective: String,
        status: String,
        checkpointJson: String,
    ): String {
        val safeId = id.ifBlank { "queue_${UUID.randomUUID()}" }
        val cv = ContentValues().apply {
            put("id", safeId)
            put("title", title.take(160))
            put("objective", objective.take(800))
            put("status", status)
            put("checkpoint_json", checkpointJson)
            put("updated_at", utcNow())
        }
        writableDatabase.insertWithOnConflict("overnight_queues", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
        return safeId
    }

    fun listOvernightQueues(limit: Int = 30): List<Map<String, Any?>> {
        val safeLimit = limit.coerceIn(1, 100)
        val rows = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(
            "SELECT id, title, objective, status, checkpoint_json, updated_at FROM overnight_queues ORDER BY updated_at DESC LIMIT ?",
            arrayOf(safeLimit.toString()),
        ).use { c ->
            while (c.moveToNext()) {
                rows.add(
                    mapOf(
                        "id" to c.getString(0),
                        "title" to c.getString(1),
                        "objective" to c.getString(2),
                        "status" to c.getString(3),
                        "checkpoint_json" to c.getString(4),
                        "updated_at" to c.getString(5),
                    )
                )
            }
        }
        return rows
    }

    fun upsertProjectContext(
        id: String,
        title: String,
        summary: String,
        designNotes: String,
        lastDecision: String,
        status: String = "ACTIVE",
    ): String {
        val safeId = id.ifBlank { "proj_${UUID.randomUUID()}" }
        val cv = ContentValues().apply {
            put("id", safeId)
            put("title", title.take(140))
            put("summary", summary.take(2000))
            put("design_notes", designNotes.take(2000))
            put("last_decision", lastDecision.take(1000))
            put("status", status)
            put("updated_at", utcNow())
        }
        writableDatabase.insertWithOnConflict("project_contexts", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
        return safeId
    }

    fun listProjectContexts(): List<Map<String, Any?>> {
        val rows = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(
            "SELECT id, title, summary, design_notes, last_decision, status, updated_at FROM project_contexts ORDER BY updated_at DESC",
            null,
        ).use { c ->
            while (c.moveToNext()) {
                rows.add(
                    mapOf(
                        "id" to c.getString(0),
                        "title" to c.getString(1),
                        "summary" to c.getString(2),
                        "design_notes" to c.getString(3),
                        "last_decision" to c.getString(4),
                        "status" to c.getString(5),
                        "updated_at" to c.getString(6),
                    )
                )
            }
        }
        return rows
    }

    fun upsertApproval(id: String, taskId: String?, title: String, reason: String, status: String) {
        val cv = ContentValues().apply {
            put("id", id)
            put("task_id", taskId)
            put("title", title.take(180))
            put("reason", reason.take(600))
            put("status", status)
            put("created_at", utcNow())
        }
        writableDatabase.insertWithOnConflict("approvals", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun listResolvedApprovalIds(): List<String> {
        val ids = mutableListOf<String>()
        readableDatabase.rawQuery(
            "SELECT id FROM approvals WHERE status IN ('APPROVED', 'CANCELLED') ORDER BY created_at DESC LIMIT 200",
            null,
        ).use { c ->
            while (c.moveToNext()) ids.add(c.getString(0))
        }
        return ids
    }

    fun upsertAutomation(
        id: String,
        name: String,
        triggerType: String,
        command: String,
        isActive: Boolean = true,
    ): String {
        val safeId = id.ifBlank { "auto_${UUID.randomUUID()}" }
        val now = utcNow()
        val existingRunCount = readableDatabase.rawQuery(
            "SELECT run_count, created_at FROM automations WHERE id = ? LIMIT 1",
            arrayOf(safeId),
        ).use { c ->
            if (c.moveToFirst()) c.getInt(0) to c.getString(1) else 0 to now
        }
        val cv = ContentValues().apply {
            put("id", safeId)
            put("name", name.take(120))
            put("trigger_type", triggerType.take(40))
            put("command", command.take(500))
            put("is_active", if (isActive) 1 else 0)
            put("run_count", existingRunCount.first)
            put("created_at", existingRunCount.second)
        }
        writableDatabase.insertWithOnConflict("automations", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
        return safeId
    }

    fun listAutomations(limit: Int = 30): List<Map<String, Any?>> {
        val safeLimit = limit.coerceIn(1, 100)
        val rows = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(
            "SELECT id, name, trigger_type, command, is_active, run_count, last_run_at, created_at FROM automations ORDER BY created_at DESC LIMIT ?",
            arrayOf(safeLimit.toString()),
        ).use { c ->
            while (c.moveToNext()) {
                rows.add(
                    mapOf(
                        "id" to c.getString(0),
                        "name" to c.getString(1),
                        "trigger_type" to c.getString(2),
                        "command" to c.getString(3),
                        "is_active" to (c.getInt(4) == 1),
                        "run_count" to c.getInt(5),
                        "last_run_at" to c.getString(6),
                        "created_at" to c.getString(7),
                    )
                )
            }
        }
        return rows
    }

    fun deleteAutomation(id: String): Boolean =
        writableDatabase.delete("automations", "id = ?", arrayOf(id)) > 0

    fun recordAutomationRun(id: String) {
        writableDatabase.execSQL(
            "UPDATE automations SET run_count = run_count + 1, last_run_at = ? WHERE id = ?",
            arrayOf(utcNow(), id),
        )
    }

    companion object {
        const val DB_NAME = "jarvis_x_standalone.db"
        const val DB_VERSION = 2

        @Volatile
        private var instance: JarvisDatabase? = null

        fun get(context: Context): JarvisDatabase {
            return instance ?: synchronized(this) {
                instance ?: JarvisDatabase(context.applicationContext).also { instance = it }
            }
        }

        fun utcNow(): String {
            val fmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
            fmt.timeZone = TimeZone.getTimeZone("UTC")
            return fmt.format(Date())
        }

        private val TABLE_DDL = listOf(
            """
            CREATE TABLE IF NOT EXISTS overnight_queues (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                objective TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'QUEUED',
                checkpoint_json TEXT NOT NULL DEFAULT '{}',
                updated_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS app_capabilities (
                app_key TEXT PRIMARY KEY,
                display_name TEXT NOT NULL,
                package_name TEXT NOT NULL,
                status TEXT NOT NULL,
                updated_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS memories (
                id TEXT PRIMARY KEY,
                key_name TEXT NOT NULL,
                content TEXT NOT NULL,
                memory_type TEXT NOT NULL DEFAULT 'general',
                version INTEGER NOT NULL DEFAULT 1,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS memory_versions (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                memory_id TEXT NOT NULL,
                version INTEGER NOT NULL,
                content TEXT NOT NULL,
                updated_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS conversations (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS messages (
                id TEXT PRIMARY KEY,
                conversation_id TEXT NOT NULL,
                role TEXT NOT NULL,
                content TEXT NOT NULL,
                created_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS tasks (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                status TEXT NOT NULL,
                assigned_agent TEXT NOT NULL,
                summary TEXT NOT NULL DEFAULT '',
                requires_approval INTEGER NOT NULL DEFAULT 0,
                approved INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS approvals (
                id TEXT PRIMARY KEY,
                task_id TEXT,
                title TEXT NOT NULL,
                reason TEXT NOT NULL,
                status TEXT NOT NULL,
                created_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS automations (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                trigger_type TEXT NOT NULL,
                command TEXT NOT NULL,
                is_active INTEGER NOT NULL DEFAULT 1,
                run_count INTEGER NOT NULL DEFAULT 0,
                last_run_at TEXT,
                created_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS notifications (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                message TEXT NOT NULL,
                severity TEXT NOT NULL DEFAULT 'info',
                is_read INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS app_settings (
                setting_key TEXT PRIMARY KEY,
                setting_value TEXT NOT NULL,
                updated_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS audit_logs (
                id TEXT PRIMARY KEY,
                action TEXT NOT NULL,
                actor TEXT NOT NULL DEFAULT 'owner',
                detail TEXT NOT NULL,
                created_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS project_contexts (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                summary TEXT NOT NULL DEFAULT '',
                design_notes TEXT NOT NULL DEFAULT '',
                last_decision TEXT NOT NULL DEFAULT '',
                status TEXT NOT NULL DEFAULT 'ACTIVE',
                updated_at TEXT NOT NULL
            )
            """.trimIndent(),
            """
            CREATE TABLE IF NOT EXISTS website_monitors (
                id TEXT PRIMARY KEY,
                label TEXT NOT NULL,
                url TEXT NOT NULL,
                last_status INTEGER,
                last_latency_ms INTEGER,
                last_title TEXT,
                mobile_ok INTEGER NOT NULL DEFAULT 0,
                broken_links_count INTEGER NOT NULL DEFAULT 0,
                last_diff TEXT NOT NULL DEFAULT '',
                last_checked_at TEXT,
                updated_at TEXT NOT NULL
            )
            """.trimIndent(),
        )
    }
}
