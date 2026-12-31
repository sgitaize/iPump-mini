// SPDX-License-Identifier: GPL-3.0-or-later
package de.sgitaize.openminipump

import android.content.Context
import android.os.BatteryManager
import de.sgitaize.minimedkit.ActiveBasalRate
import de.sgitaize.minimedkit.BatteryLog
import de.sgitaize.minimedkit.BatteryRun
import de.sgitaize.minimedkit.GlucoseReading
import de.sgitaize.minimedkit.InsulinOnBoard
import de.sgitaize.minimedkit.PumpBatteryLevel
import de.sgitaize.minimedkit.PumpMessage
import de.sgitaize.minimedkit.PumpSnapshot
import de.sgitaize.minimedkit.PumpStatus
import de.sgitaize.minimedkit.TherapyAlgorithmStates
import de.sgitaize.minimedkit.TimeInRange
import de.sgitaize.minimedkit.Treatment
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.Duration
import java.time.Instant
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

data class IobSample(val date: Instant, val units: Double)

/**
 * Holds the data read from the pump and persists it. Mutated on the main thread only; the
 * StateFlows are read by the UI and (as immutable snapshots) by the local API server.
 */
class DataStore(private val context: Context) {
    private val _readings = MutableStateFlow<List<GlucoseReading>>(emptyList())
    val readings: StateFlow<List<GlucoseReading>> = _readings
    private val _snapshot = MutableStateFlow(PumpSnapshot())
    val snapshot: StateFlow<PumpSnapshot> = _snapshot
    private val _lastDataAt = MutableStateFlow<Instant?>(null)
    val lastDataAt: StateFlow<Instant?> = _lastDataAt
    private val _treatments = MutableStateFlow<List<Treatment>>(emptyList())
    val treatments: StateFlow<List<Treatment>> = _treatments
    /** Insulin on board over time (one sample per pump refresh), for the chart details. */
    private val _iobHistory = MutableStateFlow<List<IobSample>>(emptyList())
    val iobHistory: StateFlow<List<IobSample>> = _iobHistory
    /** Reservoir and pump battery over time (about every 15 min, 30 days) for the supply forecast. */
    private val _supplyHistory = MutableStateFlow<List<SupplySample>>(emptyList())
    val supplyHistory: StateFlow<List<SupplySample>> = _supplyHistory
    /** Steps of the pump battery over the last year, see `BatteryModel`. */
    private val _batteryRuns = MutableStateFlow<List<BatteryRun>>(emptyList())
    val batteryRuns: StateFlow<List<BatteryRun>> = _batteryRuns
    /** Alerts, stops and SmartGuard changes from the pump history (30 days). */
    private val _pumpMessages = MutableStateFlow<List<PumpMessage>>(emptyList())
    val pumpMessages: StateFlow<List<PumpMessage>> = _pumpMessages
    /** When the pump status was read last (`snapshot.updatedAt` also moves with other values). */
    private val _statusAt = MutableStateFlow<Instant?>(null)
    val statusAt: StateFlow<Instant?> = _statusAt

    /** Called once per genuinely new sensor value (not for updates of a known one). */
    var onNewReading: (() -> Unit)? = null

    /** false in demo mode: nothing is written to disk, so real data stays untouched. */
    var persistenceEnabled = true
        private set

    private val retention: Duration = Duration.ofDays(14)
    private val file = File(context.filesDir, "openminipump-store.json")
    /** Writes the files; the values are immutable lists, so it needs no locks. */
    private val writer = Executors.newSingleThreadExecutor()
    private val saveQueued = AtomicBoolean()
    private val archive = GlucoseArchive(File(context.filesDir, "openminipump-archive.json"), writer)

    init {
        load()
    }

    val latest: GlucoseReading? get() = _readings.value.lastOrNull()

    /**
     * Outside 50–400 mg/dL the pump sends no number, only "below / above range". A reading with a
     * marker value then stands in for the last number, which would look current but is not.
     */
    fun outOfRange(enabled: Boolean): GlucoseReading? {
        val status = _snapshot.value.status ?: return null
        val at = _statusAt.value ?: return null
        if (!enabled || !status.sensorOn || status.sensorSignalLost) return null
        val marker = OutOfRange.marker(status.sensorMessageState) ?: return null
        if (latest?.let { it.date > at.plusSeconds(120) } == true) return null
        return GlucoseReading(at, marker, null, null)
    }

    /** What the app shows as the current value. */
    fun displayed(outOfRange: Boolean): GlucoseReading? = outOfRange(outOfRange) ?: latest

    /** Phone battery in percent, for Nightscout and the local API. */
    fun uploaderBattery(): Int? {
        val bm = context.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager ?: return null
        return bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).takeIf { it in 0..100 }
    }

    /** IOB sample closest to [date] (within 5 min). */
    fun iobAt(date: Instant): Double? = _iobHistory.value
        .minByOrNull { abs(Duration.between(it.date, date).seconds) }
        ?.takeIf { abs(Duration.between(it.date, date).seconds) <= 300 }?.units

    /**
     * One rule for every way a value comes in (live, pump history): inside the retention window,
     * at most 5 min in the future (pump and phone clocks), within the sensor range.
     */
    fun isPlausible(r: GlucoseReading, now: Instant = Instant.now()): Boolean =
        r.date >= now.minus(retention) && r.date <= now.plusSeconds(300) && r.mgdl in PLAUSIBLE_RANGE

    fun add(reading: GlucoseReading) {
        if (!isPlausible(reading)) return
        val list = _readings.value.toMutableList()
        // Same sensor record (offset) or a value within 2 minutes counts as duplicate.
        val i = list.indexOfLast {
            (it.sessionOffsetMinutes != null && it.sessionOffsetMinutes == reading.sessionOffsetMinutes &&
                abs(Duration.between(it.date, reading.date).seconds) < 3600) ||
                abs(Duration.between(it.date, reading.date).seconds) < 120
        }
        if (i >= 0) {
            list[i] = reading
            list.sortBy { it.date }
            _readings.value = list
            touched()
            return
        }
        list.add(reading)
        list.sortBy { it.date }
        val cutoff = Instant.now().minus(retention)
        list.removeAll { it.date < cutoff }
        _readings.value = list
        touched()
        onNewReading?.invoke()
    }

    /**
     * Merges values from the pump history. Does not trigger the "new reading" upload;
     * returns the values that were actually new.
     */
    fun merge(incoming: List<GlucoseReading>): List<GlucoseReading> {
        val list = _readings.value.toMutableList()
        val added = mutableListOf<GlucoseReading>()
        val now = Instant.now()
        for (r in incoming) {
            if (!isPlausible(r, now)) continue
            if (list.any { abs(Duration.between(it.date, r.date).seconds) < 120 }) continue
            list.add(r)
            added.add(r)
        }
        if (added.isEmpty()) return emptyList()
        list.sortBy { it.date }
        _readings.value = list
        touched()
        return added
    }

    /** Adds pump history treatments (deduplicated by sequence number); returns the new ones. */
    fun addTreatments(incoming: List<Treatment>): List<Treatment> {
        val known = _treatments.value.map { it.id }.toSet()
        val new = incoming.filter { it.id !in known }
        if (new.isEmpty()) return emptyList()
        val cutoff = Instant.now().minus(retention)
        _treatments.value = (_treatments.value + new).sortedBy { it.date }.filter { it.date >= cutoff }
        touched()
        return new
    }

    fun resetTreatments() {
        _treatments.value = emptyList()
        save() // no new data: `lastDataAt` stays
    }

    /** Stored basal rates are wrong for times with SmartGuard (written before that was known). */
    fun resetBasalRates() {
        _treatments.value = _treatments.value.filter { it.kind != Treatment.Kind.BASAL_CHANGE }
        save()
    }

    fun addMessages(incoming: List<PumpMessage>) {
        _pumpMessages.value = PumpMessageLog.merge(incoming, _pumpMessages.value, Instant.now()) ?: return
        touched()
    }

    /** Battery value straight from the pump. */
    fun setPumpBattery(percent: Int) {
        if (persistenceEnabled) _batteryRuns.value = BatteryLog.record(percent, Instant.now(), _batteryRuns.value)
        update { it.copy(pumpBatteryPercent = percent) }
    }

    fun setStatus(status: PumpStatus) {
        _statusAt.value = Instant.now()
        update { it.copy(status = status) }
    }

    fun update(change: (PumpSnapshot) -> PumpSnapshot) {
        val old = _snapshot.value
        val new = change(old).copy(updatedAt = Instant.now())
        val iob = new.iob
        val lastSample = _iobHistory.value.lastOrNull()
        if (iob != null && (iob != old.iob || lastSample == null || Duration.between(lastSample.date, Instant.now()).seconds > 240)) {
            val cutoff = Instant.now().minus(retention)
            _iobHistory.value = (_iobHistory.value + IobSample(Instant.now(), iob.units)).filter { it.date >= cutoff }
        }
        _snapshot.value = new
        // Reservoir and battery as a supply sample (at most every 15 min).
        if (persistenceEnabled) {
            val reservoir = new.status?.takeIf { it.reservoirAttached }?.reservoirUnits
            _supplyHistory.value = SupplyHistory.record(SupplySample(Instant.now(), reservoir, new.pumpBatteryPercent?.toDouble()), _supplyHistory.value)
        }
        touched()
    }

    private fun touched() {
        _lastDataAt.value = Instant.now()
        save()
        if (persistenceEnabled) archive.saveIfDue(_readings.value, _treatments.value)
    }

    /** Everything stored of the last 90 days, for the report and the weekly review. */
    suspend fun history(): GlucoseArchive.Content {
        val readings = _readings.value
        val treatments = _treatments.value
        return withContext(Dispatchers.IO) {
            (if (persistenceEnabled) archive.load() else DemoData.older(Instant.now())).merged(readings, treatments, Instant.now())
        }
    }

    // MARK: Demo mode

    /**
     * Synthetic values for demo mode (trying the app, screenshots). Disables saving and adds
     * a new simulated value every 5 minutes.
     */
    fun loadDemoData() {
        persistenceEnabled = false
        val now = Instant.now()
        _readings.value = DemoData.readings(now)
        _treatments.value = DemoData.treatments(now)
        _supplyHistory.value = DemoData.supplies(now)
        _batteryRuns.value = DemoData.batteryRuns(now)
        _pumpMessages.value = DemoData.messages(now)
        // Ends at the current IOB of the status below (1.85 U) and decays towards it.
        _iobHistory.value = (0 until 72).map { IobSample(now.minusSeconds((71L - it) * 300), 1.85 + (71 - it) * 0.03) }
        _snapshot.value = PumpSnapshot(
            updatedAt = now,
            status = PumpStatus(PumpStatus.RUN, PumpStatus.OPERATIONAL_READY, 142.0, true, 1, 0),
            iob = InsulinOnBoard(1.85, 150),
            timeInRange = TimeInRange(false, 14, 2, 84, 98),
            algorithm = TherapyAlgorithmStates(TherapyAlgorithmStates.AUTO_BASAL, 0, null, null),
            basal = ActiveBasalRate(1, 0.85, null, null),
            pumpBatteryPercent = 75,
            transmitterBatteryPercent = 100,
            sensorEnd = now.plusSeconds(3 * 86400 + 5 * 3600),
        )
        _statusAt.value = now
        _lastDataAt.value = now
        OpenMinipumpApp.main.removeCallbacks(demoTick)
        OpenMinipumpApp.main.postDelayed(demoTick, 300_000)
    }

    /** Adds a new simulated value every 5 minutes. */
    private val demoTick: Runnable = object : Runnable {
        override fun run() {
            val t = Instant.now().epochSecond / 300.0
            add(GlucoseReading(Instant.now(), (130 + 50 * sin(t / 9)).toInt(), 50.0 / 45.0 * cos(t / 9), null))
            OpenMinipumpApp.main.postDelayed(this, 300_000)
        }
    }

    // MARK: Persistence

    /** Several changes in a row (one pump update has about ten) are written once. */
    private fun save() {
        if (!persistenceEnabled || saveQueued.getAndSet(true)) return
        writer.execute {
            saveQueued.set(false)
            write()
        }
    }

    private fun write() {
        try {
            val json = JSONObject()
            json.put("readings", JSONArray(_readings.value.map(::readingJson)))
            json.put("snapshot", snapshotJson(_snapshot.value))
            _lastDataAt.value?.let { json.put("lastDataAt", it.toEpochMilli()) }
            _statusAt.value?.let { json.put("statusAt", it.toEpochMilli()) }
            json.put("treatments", JSONArray(_treatments.value.map(::treatmentJson)))
            json.put("iobHistory", JSONArray(_iobHistory.value.map { JSONObject().put("date", it.date.toEpochMilli()).put("units", it.units) }))
            json.put("supplyHistory", JSONArray(_supplyHistory.value.map {
                JSONObject().put("date", it.date.toEpochMilli()).putOpt("reservoir", it.reservoir).putOpt("battery", it.battery)
            }))
            json.put("batteryRuns", JSONArray(_batteryRuns.value.map {
                JSONObject().put("level", it.level.percent).put("first", it.first.toEpochMilli()).put("last", it.last.toEpochMilli())
            }))
            json.put("pumpMessages", JSONArray(_pumpMessages.value.map {
                JSONObject().put("id", it.id).put("date", it.date.toEpochMilli()).put("source", it.source.name).put("code", it.code)
                    .putOpt("alert", it.alertId).putOpt("status", it.status).put("silenced", it.silenced).put("aux", JSONArray(it.aux))
            }))
            file.writeAtomically(json)
        } catch (_: Exception) {
        }
    }

    private fun load() {
        if (!file.exists()) return
        try {
            val json = JSONObject(file.readText())
            _readings.value = json.optJSONArray("readings").objects().map(::readingFrom)
            json.optJSONObject("snapshot")?.let { _snapshot.value = snapshotFrom(it) }
            if (json.has("lastDataAt")) _lastDataAt.value = Instant.ofEpochMilli(json.getLong("lastDataAt"))
            _statusAt.value = json.optLongOrNull("statusAt")?.let(Instant::ofEpochMilli)
            _treatments.value = json.optJSONArray("treatments").objects().mapNotNull(::treatmentFrom)
            _iobHistory.value = json.optJSONArray("iobHistory").objects().map {
                IobSample(Instant.ofEpochMilli(it.getLong("date")), it.getDouble("units"))
            }
            _supplyHistory.value = json.optJSONArray("supplyHistory").objects().map {
                SupplySample(Instant.ofEpochMilli(it.getLong("date")), it.optDoubleOrNull("reservoir"), it.optDoubleOrNull("battery"))
            }
            _batteryRuns.value = json.optJSONArray("batteryRuns").objects().map {
                BatteryRun(PumpBatteryLevel.of(it.getInt("level")), Instant.ofEpochMilli(it.getLong("first")), Instant.ofEpochMilli(it.getLong("last")))
            }
            _pumpMessages.value = json.optJSONArray("pumpMessages").objects().map {
                val aux = it.getJSONArray("aux")
                PumpMessage(
                    it.getLong("id"), Instant.ofEpochMilli(it.getLong("date")), PumpMessage.Source.valueOf(it.getString("source")), it.getInt("code"),
                    it.optIntOrNull("alert"), it.optIntOrNull("status"), it.getBoolean("silenced"), List(aux.length()) { i -> aux.getInt(i) },
                )
            }
            // Up to beta 6 the first start stored a time without any data; the app then looked paired.
            if (_readings.value.isEmpty() && _treatments.value.isEmpty() && _snapshot.value.status == null) _lastDataAt.value = null
        } catch (_: Exception) {
        }
    }

    private fun snapshotJson(s: PumpSnapshot): JSONObject = JSONObject().apply {
        put("updatedAt", s.updatedAt.toEpochMilli())
        s.status?.let {
            put("status", JSONObject().put("tcs", it.therapyControlState).put("ops", it.operationalState).put("res", it.reservoirUnits)
                .put("att", it.reservoirAttached).put("con", it.sensorConnectivity).put("msg", it.sensorMessageState))
        }
        s.iob?.let { put("iob", JSONObject().put("units", it.units).putOpt("remaining", it.remainingDurationMinutes)) }
        s.timeInRange?.let {
            put("tir", JSONObject().put("ned", it.notEnoughData).put("above", it.abovePercent).put("below", it.belowPercent)
                .put("in", it.inRangePercent).put("sg", it.smartGuardPercent))
        }
        s.algorithm?.let {
            put("algo", JSONObject().putOpt("shield", it.shieldState).putOpt("ready", it.readinessState)
                .putOpt("temp", it.tempTargetMinutes).putOpt("safe", it.safeBasalMinutes))
        }
        s.basal?.let {
            put("basal", JSONObject().put("profile", it.profileNumber).put("rate", it.unitsPerHour)
                .putOpt("temp", it.tempBasalUnitsPerHour).putOpt("tempRemaining", it.tempBasalRemainingMinutes))
        }
        putOpt("pumpBattery", s.pumpBatteryPercent)
        putOpt("transmitterBattery", s.transmitterBatteryPercent)
        s.sensorStart?.let { put("sensorStart", it.toEpochMilli()) }
        s.sensorEnd?.let { put("sensorEnd", it.toEpochMilli()) }
    }

    private fun snapshotFrom(o: JSONObject) = PumpSnapshot(
        updatedAt = Instant.ofEpochMilli(o.optLong("updatedAt", 0)),
        status = o.optJSONObject("status")?.let {
            PumpStatus(it.getInt("tcs"), it.getInt("ops"), it.getDouble("res"), it.getBoolean("att"), it.getInt("con"), it.getInt("msg"))
        },
        iob = o.optJSONObject("iob")?.let { InsulinOnBoard(it.getDouble("units"), it.optIntOrNull("remaining")) },
        timeInRange = o.optJSONObject("tir")?.let {
            TimeInRange(it.getBoolean("ned"), it.getInt("above"), it.getInt("below"), it.getInt("in"), it.getInt("sg"))
        },
        algorithm = o.optJSONObject("algo")?.let {
            TherapyAlgorithmStates(it.optIntOrNull("shield"), it.optIntOrNull("ready"), it.optIntOrNull("temp"), it.optIntOrNull("safe"))
        },
        basal = o.optJSONObject("basal")?.let {
            ActiveBasalRate(it.getInt("profile"), it.getDouble("rate"), it.optDoubleOrNull("temp"), it.optIntOrNull("tempRemaining"))
        },
        pumpBatteryPercent = o.optIntOrNull("pumpBattery"),
        transmitterBatteryPercent = o.optIntOrNull("transmitterBattery"),
        sensorStart = o.optLongOrNull("sensorStart")?.let(Instant::ofEpochMilli),
        sensorEnd = o.optLongOrNull("sensorEnd")?.let(Instant::ofEpochMilli),
    )

    companion object {
        /** The sensor reports 40–400 mg/dL; anything else is a decoding or transfer error. */
        val PLAUSIBLE_RANGE = 40..400
    }
}

// JSON of the store and of the archive

internal fun readingJson(r: GlucoseReading): JSONObject = JSONObject().put("date", r.date.toEpochMilli()).put("mgdl", r.mgdl)
    .putOpt("trend", r.trendMgdlPerMin).putOpt("offset", r.sessionOffsetMinutes)

internal fun readingFrom(o: JSONObject) =
    GlucoseReading(Instant.ofEpochMilli(o.getLong("date")), o.getInt("mgdl"), o.optDoubleOrNull("trend"), o.optIntOrNull("offset"))

internal fun treatmentJson(t: Treatment): JSONObject =
    JSONObject().put("id", t.id).put("date", t.date.toEpochMilli()).put("kind", t.kind.name).putOpt("value", t.value)

internal fun treatmentFrom(o: JSONObject): Treatment? {
    val kind = Treatment.Kind.entries.firstOrNull { it.name == o.getString("kind") } ?: return null
    return Treatment(o.getLong("id"), Instant.ofEpochMilli(o.getLong("date")), kind, o.optDoubleOrNull("value"))
}

internal fun File.writeAtomically(json: JSONObject) {
    val tmp = File(parentFile, "$name.tmp")
    tmp.writeText(json.toString())
    if (!tmp.renameTo(this)) tmp.delete()
}

internal fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
private fun JSONObject.optDoubleOrNull(key: String): Double? = if (has(key) && !isNull(key)) getDouble(key) else null
private fun JSONObject.optIntOrNull(key: String): Int? = if (has(key) && !isNull(key)) getInt(key) else null
private fun JSONObject.optLongOrNull(key: String): Long? = if (has(key) && !isNull(key)) getLong(key) else null
