package local.deyli.app

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** Small JSON files in the app's private storage. Writes are atomic (temp file + rename), like src/store.js. */
object Store {
    fun file(context: Context, name: String) = File(context.filesDir, name)

    fun readText(file: File): String? = try { if (file.exists()) file.readText() else null } catch (_: Exception) { null }
    fun readJson(context: Context, name: String): JSONObject? = readText(file(context, name))?.let { runCatching { JSONObject(it) }.getOrNull() }
    fun readArray(context: Context, name: String): JSONArray? = readText(file(context, name))?.let { runCatching { JSONArray(it) }.getOrNull() }

    fun writeText(target: File, text: String) {
        target.parentFile?.mkdirs()
        val temp = File(target.parentFile, "${target.name}.${Thread.currentThread().id}.tmp") // chunk threads write manifests concurrently
        temp.writeText(text)
        if (!temp.renameTo(target)) { target.delete(); temp.renameTo(target) }
    }
    fun writeJson(context: Context, name: String, value: JSONObject) = writeText(file(context, name), value.toString())
    fun writeArray(context: Context, name: String, value: JSONArray) = writeText(file(context, name), value.toString())
}

/** User settings (SharedPreferences): network, display. Keys mirror the iOS UserDefaults names. */
class Settings(context: Context) {
    private val prefs = context.getSharedPreferences("deyli", Context.MODE_PRIVATE)

    var discovery: Boolean
        get() = prefs.getBoolean("deyli-discovery", true)
        set(value) = prefs.edit().putBoolean("deyli-discovery", value).apply()
    var port: Int
        get() = prefs.getInt("deyli-port", DeyliProtocol.DEFAULT_PORT)
        set(value) = prefs.edit().putInt("deyli-port", value).apply()
    /** Minutes a received share's code stays valid; 0 = no timer. */
    var codeTimeout: Int
        get() = prefs.getInt("deyli-code-timeout", DeyliProtocol.DEFAULT_CODE_TIMEOUT).takeIf { it in DeyliProtocol.CODE_TIMEOUTS } ?: DeyliProtocol.DEFAULT_CODE_TIMEOUT
        set(value) = prefs.edit().putInt("deyli-code-timeout", value).apply()
    var manual: List<String>
        get() = runCatching { JSONArray(prefs.getString("deyli-manual", "[]")).let { a -> List(a.length()) { a.getString(it) } } }.getOrDefault(emptyList())
        set(value) = prefs.edit().putString("deyli-manual", JSONArray(value).toString()).apply()
    /** "dark", "light"; dark is the default like the other apps. */
    var theme: String
        get() = prefs.getString("deyli-theme", "dark") ?: "dark"
        set(value) = prefs.edit().putString("deyli-theme", value).apply()
    var accent: String
        get() = prefs.getString("deyli-accent", "auto") ?: "auto"
        set(value) = prefs.edit().putString("deyli-accent", value).apply()
}
