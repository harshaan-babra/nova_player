package com.novaplayer.nova_player

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import java.io.File

/**
 * A folder the user picked through the system folder picker, searched (including
 * subfolders) for "<song file name without extension>.lrc" and covers ".jpg". Only
 * this folder is reachable, so no broad storage permission is needed. Downloaded and
 * translated lyrics and covers are saved into it, next to the song when it is inside it.
 */
class LrcFolder(private val context: Context) {
    /** Covers Dart saved in app storage because no writable folder is set. */
    private val appCovers = File(context.filesDir, "covers")

    /** "Song.jpg" for the song [fileName] at [path] here, else in app storage. */
    fun savedCover(fileName: String?, path: String?): ByteArray? {
        if (fileName.isNullOrEmpty()) return null
        return runCatching { coverFor(fileName, path) }.getOrNull()
            ?: File(appCovers, "${fileName.substringBeforeLast('.').replace('/', '_')}.jpg")
                .takeIf { it.exists() }?.readBytes()
    }

    /**
     * Every saved cover as a URI the notification can load, all keys lower case:
     * "tree", this folder's path; "byPath", covers here by song path without
     * extension; "byName" and "app", here and in app storage by song name, for
     * songs outside this folder. Dart picks one like [find].
     */
    fun allCovers(): Map<String, Any?> {
        val app = appCovers.listFiles().orEmpty().filter { it.name.endsWith(".jpg") }
            .associate { it.name.removeSuffix(".jpg").lowercase() to Uri.fromFile(it).toString() }
        val tree = treeUri?.let(DocumentsContract::getTreeDocumentId)?.lowercase()
        val jpgs = runCatching { cachedIndex().filterKeys { it.endsWith(".jpg") } }.getOrDefault(emptyMap())
        return mapOf(
            "tree" to tree?.let(::pathOf),
            "byPath" to jpgs.entries.associate {
                "${pathOf(it.key.substringBeforeLast('/'))}/${it.key.substringAfterLast('/').removeSuffix(".jpg")}" to
                    it.value.toString()
            },
            "byName" to byName(jpgs).entries.associate { it.key.removeSuffix(".jpg") to it.value.toString() },
            "app" to app,
        )
    }

    private val prefs = context.getSharedPreferences("nova_lyrics", Context.MODE_PRIVATE)
    /** Files here by "<folder document id>/<key>", lower case, in walk order. */
    private var index: Map<String, Uri>? = null

    /** [index] by key alone, first found wins; for songs outside this folder. */
    private var names: Map<String, Uri>? = null

    /** Call holding the lock. */
    private fun setIndex(found: Map<String, Uri>?) {
        index = found
        names = null
    }

    private val treeUri: Uri?
        get() = prefs.getString(KEY, null)?.let(Uri::parse)

    /** Path inside the storage volume, e.g. "Music" for primary:Music. */
    fun displayName(): String? = treeUri?.let {
        DocumentsContract.getTreeDocumentId(it).substringAfter(':').ifEmpty { "Storage root" }
    }

    /** Whether lyrics can be saved here (folders picked before saving existed are read only). */
    fun writable(): Boolean = treeUri?.let { tree ->
        context.contentResolver.persistedUriPermissions.any { it.uri == tree && it.isWritePermission }
    } ?: false

    fun set(uri: Uri) {
        val readWrite = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        try {
            context.contentResolver.takePersistableUriPermission(uri, readWrite)
        } catch (_: SecurityException) {
            context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        treeUri?.takeIf { it != uri }?.let(::release)
        prefs.edit().putString(KEY, uri.toString()).apply()
        synchronized(this) {
            setIndex(null)
            indexFile.delete()
        }
    }

    fun clear() {
        treeUri?.let(::release)
        prefs.edit().remove(KEY).apply()
        synchronized(this) {
            setIndex(null)
            indexFile.delete()
        }
    }

    /**
     * The file [key] belongs to for the song at [path]: a song inside this folder
     * only gets the one next to it, so another album's "01.jpg" never counts as
     * its own; a song elsewhere gets the first of that name.
     */
    private fun find(index: Map<String, Uri>, path: String?, key: String): Uri? {
        val tree = treeUri?.let(DocumentsContract::getTreeDocumentId)?.lowercase() ?: return null
        val dir = path?.let(::folderOf)?.lowercase()
        if (dir != null && inside(dir, tree)) return index["$dir/$key"]
        val byName = synchronized(this) {
            if (this.index === index) names ?: byName(index).also { names = it } else null
        } ?: byName(index)
        return byName[key]
    }

    private fun byName(index: Map<String, Uri>): Map<String, Uri> = LinkedHashMap<String, Uri>().also {
        for ((full, uri) in index) it.putIfAbsent(full.substringAfterLast('/'), uri)
    }

    /** Lyrics for a song file at [path]; [suffix] ".en" finds its saved English translation. */
    fun lyricsFor(fileName: String, path: String?, suffix: String = ""): String? {
        val base = fileName.substringBeforeLast('.').lowercase() + suffix
        if (base.isEmpty()) return null
        val uri = find(indexOrBuild(), path, base) ?: return null
        return context.contentResolver.openInputStream(uri)?.use {
            it.readBytes().toString(Charsets.UTF_8).removePrefix("﻿")
        }
    }

    /** A saved cover ("Song.jpg" for "Song.flac"), using the index only if it is already built. */
    fun coverFor(fileName: String, path: String?): ByteArray? {
        val uri = find(cachedIndex(), path, fileName.substringBeforeLast('.').lowercase() + ".jpg") ?: return null
        return context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
    }

    /** Text of every .cue sheet in this folder; UTF-8, else Windows-1252 as older rippers wrote. */
    fun cueSheets(): List<String> = indexOrBuild().filterKeys { it.endsWith(".cue") }.values.mapNotNull { uri ->
        runCatching {
            val bytes = context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }
            val decoder = Charsets.UTF_8.newDecoder()
            runCatching { decoder.decode(java.nio.ByteBuffer.wrap(bytes)).toString() }
                .getOrElse { String(bytes, charset("windows-1252")) }
                .removePrefix("\uFEFF")
        }.getOrNull()
    }

    /** Deletes the file saved as [name] (e.g. "Song.jpg") for the song at [path]; false when there is none. */
    fun delete(name: String, path: String?): Boolean {
        val uri = find(cachedIndex(), path, keyOf(name)) ?: return false
        if (!DocumentsContract.deleteDocument(context.contentResolver, uri)) return false
        synchronized(this) {
            val updated = (index ?: emptyMap()).filterValues { it != uri }
            setIndex(updated)
            saveIndex(updated)
        }
        return true
    }

    private fun cachedIndex(): Map<String, Uri> =
        synchronized(this) { index ?: loadSaved()?.also(::setIndex) } ?: emptyMap()

    /** Saved index, so lookups don't walk the folder (tens of seconds) each app run. */
    private val indexFile = File(context.filesDir, "lrc_index.tsv")

    /** The index from memory or disk; built only the first time. */
    fun indexOrBuild(): Map<String, Uri> {
        synchronized(this) {
            index?.let { return it }
            loadSaved()?.let { setIndex(it); return it }
        }
        return rebuild()
    }

    /** Re-walks the folder (picks up new .lrc files); lookups keep the old index meanwhile. */
    fun rebuild(): Map<String, Uri> {
        val tree = treeUri ?: return emptyMap()
        val found = scan(tree)
        synchronized(this) {
            if (treeUri != tree) return found // folder changed mid-scan; drop the result
            setIndex(found)
            saveIndex(found)
        }
        return found
    }

    private fun saveIndex(found: Map<String, Uri>) {
        indexFile.writeText(found.entries.joinToString("\n") { "${it.key}\t${it.value}" })
    }

    /**
     * Writes [bytes] as [name] (e.g. "Song.lrc") into the song's own folder when that is
     * inside this folder, else into this folder; replaces a file of that name already
     * in that same folder, never one next to another song. False when no folder is set
     * or it is read only.
     */
    fun save(songPath: String?, name: String, bytes: ByteArray): Boolean {
        val tree = treeUri ?: return false
        if (!writable()) return false
        val key = keyOf(name)
        val treeDoc = DocumentsContract.getTreeDocumentId(tree)
        val dir = saveDir(songPath, treeDoc)
        val full = "${dir.lowercase()}/$key"
        val uri = indexOrBuild()[full] ?: DocumentsContract.createDocument(
            context.contentResolver,
            DocumentsContract.buildDocumentUriUsingTree(tree, dir),
            "application/octet-stream", // keeps the name as given
            name,
        ) ?: return false
        context.contentResolver.openOutputStream(uri, "wt")?.use { it.write(bytes) }
            ?: return false
        synchronized(this) {
            val updated = (index ?: emptyMap()) + (full to uri)
            setIndex(updated)
            saveIndex(updated)
        }
        return true
    }

    private fun loadSaved(): Map<String, Uri>? {
        if (treeUri == null || !indexFile.exists()) return null
        val saved = indexFile.readLines().mapNotNull { line ->
            val tab = line.indexOf('\t')
            if (tab < 0) null else line.substring(0, tab) to Uri.parse(line.substring(tab + 1))
        }.toMap()
        // Saved before keys held the folder: walk again rather than mix two songs' files.
        return saved.takeIf { it.keys.all { key -> '/' in key } }
    }

    private fun scan(tree: Uri): Map<String, Uri> {
        val found = LinkedHashMap<String, Uri>()
        val columns = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
        )
        try {
            val pending = ArrayDeque(listOf(DocumentsContract.getTreeDocumentId(tree)))
            while (pending.isNotEmpty()) {
                val dir = pending.removeFirst()
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, dir)
                context.contentResolver.query(children, columns, null, null, null)?.use { cursor ->
                    while (cursor.moveToNext()) {
                        val id = cursor.getString(0)
                        val name = cursor.getString(1) ?: continue
                        if (cursor.getString(2) == Document.MIME_TYPE_DIR) {
                            pending.add(id)
                        } else if (name.endsWith(".lrc", ignoreCase = true) ||
                            name.endsWith(".jpg", ignoreCase = true) ||
                            name.endsWith(".cue", ignoreCase = true)
                        ) {
                            found.putIfAbsent(
                                "${dir.lowercase()}/${keyOf(name)}",
                                DocumentsContract.buildDocumentUriUsingTree(tree, id),
                            )
                        }
                    }
                }
            }
        } catch (_: Exception) {
            // Folder deleted or access revoked: behave as if it has no lyrics.
        }
        return found
    }

    private fun release(uri: Uri) {
        val readWrite = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        runCatching { context.contentResolver.releasePersistableUriPermission(uri, readWrite) }
            .recoverCatching {
                context.contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
    }

    internal companion object {
        const val KEY = "tree_uri"

        /** Whether folder [dir] is [tree] or inside it; both document ids, lower case. */
        fun inside(dir: String, tree: String): Boolean =
            dir == tree || dir.startsWith(if (tree.endsWith(':')) tree else "$tree/")

        /** "/storage/emulated/0/Music" for "primary:Music", the reverse of [documentIdOf]. */
        fun pathOf(documentId: String): String {
            val volume = documentId.substringBefore(':')
            val rest = documentId.substringAfter(':')
            val root = if (volume == "primary") "/storage/emulated/0" else "/storage/$volume"
            return if (rest.isEmpty()) root else "$root/$rest"
        }

        /** "song" for "Song.lrc", "song.en" for "Song.en.lrc", "song.jpg" for a cover. */
        fun keyOf(name: String): String =
            if (name.endsWith(".lrc", ignoreCase = true)) name.dropLast(4).lowercase() else name.lowercase()

        /** Folder a song's file is saved in: next to the song inside [treeDoc], else at its top. */
        fun saveDir(songPath: String?, treeDoc: String): String =
            songPath?.let(::folderOf)?.takeIf { inside(it.lowercase(), treeDoc.lowercase()) } ?: treeDoc

        /** "primary:Music/Song.flac" for /storage/emulated/0/Music/Song.flac, as document ids go. */
        fun documentIdOf(path: String): String? {
            val primary = "/storage/emulated/0/"
            return when {
                path.startsWith(primary) -> "primary:" + path.removePrefix(primary)
                path.startsWith("/storage/") -> path.removePrefix("/storage/").let {
                    "${it.substringBefore('/')}:${it.substringAfter('/')}"
                }
                else -> null
            }
        }

        /** Folder document id of the file at [path]: "primary:Music" for /storage/emulated/0/Music/Song.flac. */
        fun folderOf(path: String): String? = documentIdOf(path)?.let { id ->
            if ('/' in id) id.substringBeforeLast('/') else id.substringBefore(':') + ":"
        }
    }
}
