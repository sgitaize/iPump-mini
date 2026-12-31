// SPDX-License-Identifier: GPL-3.0-or-later
// Pump battery outlook. The 780G reports its AA battery in five steps only (100, 75, 50, 25,
// 0 %, OpenMinimed pump-services.md), so there is no curve to extrapolate: for days nothing
// changes, then the value jumps by 25. The model therefore learns how long *this* user's
// batteries stay on each step and adds up the steps that are left until "low".
// Same code as the Swift package (PumpBattery.swift).
package de.sgitaize.minimedkit

import java.time.Instant
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** The battery steps the pump reports. [title]: German source text, localised by the app. */
enum class PumpBatteryLevel(val percent: Int, val title: String) {
    EMPTY(0, "Leer"), LOW(25, "Schwach"), MEDIUM(50, "Mittel"), HIGH(75, "Hoch"), FULL(100, "Voll");

    companion object {
        /** Nearest step for a reported percentage. */
        fun of(percent: Int): PumpBatteryLevel = entries.minByOrNull { abs(it.percent - percent) }!!
    }
}

/** A stretch of time in which the pump reported the same step. */
data class BatteryRun(val level: PumpBatteryLevel, val first: Instant, val last: Instant)

/**
 * Compact log of the battery steps: one entry per change instead of one per reading, so a
 * year fits into a few hundred entries.
 */
object BatteryLog {
    const val RETENTION_SECONDS = 400 * 86400L
    const val MAX_RUNS = 1000

    /** After a longer pause the same step may belong to another battery: start a new entry. */
    private const val MAX_PAUSE = 2 * 86400L

    /** The log with the new value added. */
    fun record(percent: Int, at: Instant, runs: List<BatteryRun>): List<BatteryRun> {
        val level = PumpBatteryLevel.of(percent)
        val last = runs.lastOrNull()
        if (last != null) {
            if (at < last.last) return runs
            if (last.level == level && at.since(last.last) <= MAX_PAUSE) return runs.dropLast(1) + last.copy(last = at)
        }
        return (runs + BatteryRun(level, at, at)).filter { it.last >= at.minusSeconds(RETENTION_SECONDS) }.takeLast(MAX_RUNS)
    }
}

/** What can honestly be said about the pump battery. */
data class BatteryOutlook(
    val level: PumpBatteryLevel,
    /** When the battery was inserted; null if that was before the log started. */
    val inserted: Instant?,
    val state: State,
    /** Batteries the estimate is based on (the least number of observations of a step). */
    val batteries: Int,
) {
    sealed class State {
        /** "Low" or "empty" is reached: replace it. */
        object Replace : State()

        /** The steps still ahead were not observed from start to end yet. */
        object Learning : State()

        /** When the battery will probably reach "low". */
        data class LowAt(val date: Instant, val earliest: Instant, val latest: Instant) : State()
    }
}

/** Learns the duration of each step from past batteries and predicts when the current one gets low. */
class BatteryModel {
    /** [uncertainty]: length of the data gap in which the change happened, seconds. */
    internal data class Step(val level: PumpBatteryLevel, val entered: Instant, val uncertainty: Double)

    /** One battery from insertion to replacement. [startKnown] is false for the first one: its insertion was not seen. */
    internal class Cycle(val startKnown: Boolean, val steps: MutableList<Step>)

    internal fun cycles(runs: List<BatteryRun>): List<Cycle> {
        val out = mutableListOf<Cycle>()
        for ((i, run) in runs.withIndex()) {
            val cycle = out.lastOrNull()
            if (cycle == null) {
                out += Cycle(false, mutableListOf(Step(run.level, run.first, 0.0)))
                continue
            }
            val current = cycle.steps.last()
            if (run.level == current.level) continue
            val gap = max(0.0, run.first.since(runs[i - 1].last))
            val step = Step(run.level, run.first.plusSec(-gap / 2), gap)
            if (run.level < current.level) {
                cycle.steps += step
                continue
            }
            // A rise: new battery, or just wavering?
            val above = runs.drop(i).takeWhile { it.level > current.level }
            val lasted = above.last().last.since(run.first)
            val fellBack = i + above.size < runs.size
            val large = run.level.percent - current.level.percent >= 50
            if (lasted < (if (large) GLITCH else SETTLE) && (fellBack || !large)) continue
            if (cycle.startKnown && cycle.steps.size == 1 && run.first.since(current.entered) < AFTER_INSERT) {
                cycle.steps[0] = current.copy(level = run.level)
            } else {
                out += Cycle(true, mutableListOf(step))
            }
        }
        return out
    }

    /** Observed durations per step (latest first, at most [MEMORY]), only steps seen from start to end. */
    internal fun durations(cycles: List<Cycle>): Map<PumpBatteryLevel, List<Double>> {
        val out = mutableMapOf<PumpBatteryLevel, MutableList<Double>>()
        for (cycle in cycles.reversed()) {
            for (k in 0 until cycle.steps.size - 1) {
                if (k == 0 && !cycle.startKnown) continue
                val step = cycle.steps[k]
                val next = cycle.steps[k + 1]
                val d = next.entered.since(step.entered)
                if (d <= 0 || step.uncertainty + next.uncertainty > max(6 * 3600.0, 0.3 * d)) continue
                val list = out.getOrPut(step.level) { mutableListOf() }
                if (list.size < MEMORY) list += d
            }
        }
        return out
    }

    /** null without a current value. */
    fun outlook(runs: List<BatteryRun>, now: Instant): BatteryOutlook? {
        val last = runs.lastOrNull() ?: return null
        if (now.since(last.last) > MAX_STALENESS) return null
        val cycles = cycles(runs)
        val cycle = cycles.last()
        val current = cycle.steps.last()
        // The reported step is shown as it is; the calculation ignores wavering.
        val out = BatteryOutlook(last.level, if (cycle.startKnown) cycle.steps[0].entered else null, BatteryOutlook.State.Learning, 0)
        if (current.level <= PumpBatteryLevel.LOW) return out.copy(state = BatteryOutlook.State.Replace)
        val known = durations(cycles)
        val ahead = PumpBatteryLevel.entries.filter { it > PumpBatteryLevel.LOW && it <= current.level }
        if (ahead.any { it !in known }) return out

        var early = 0.0
        var mid = 0.0
        var late = 0.0
        for (level in ahead) {
            val d = known.getValue(level).sorted()
            // One battery says little about the spread, several show it themselves.
            var lo = if (d.size == 1) d[0] * 0.65 else d.first() * 0.85
            var hi = if (d.size == 1) d[0] * 1.35 else d.last() * 1.15
            var m = if (d.size % 2 == 1) d[d.size / 2] else (d[d.size / 2 - 1] + d[d.size / 2]) / 2
            if (level == current.level) {
                val typical = m
                val elapsed = max(0.0, now.since(current.entered))
                lo = max(0.0, lo - elapsed)
                hi = max(hi - elapsed, typical * 0.25) // already longer than ever before
                m = min(max(m - elapsed, hi / 2), hi)
                // Insertion not seen: part of this step passed before the log started.
                if (cycle.steps.size == 1 && !cycle.startKnown) {
                    lo = 0.0
                    m = min(m, hi / 2)
                }
            }
            early += lo
            mid += m
            late += hi
        }
        return out.copy(
            batteries = ahead.minOf { known.getValue(it).size },
            state = BatteryOutlook.State.LowAt(now.plusSec(mid), now.plusSec(early), now.plusSec(late)),
        )
    }

    private companion object {
        /**
         * A rise by one step counts as a new battery only if it lasts this long; the reported step
         * wavers around a threshold (temperature, load).
         */
        const val SETTLE = 24 * 3600.0

        /** A larger rise that is gone again after this time was a glitch. */
        const val GLITCH = 2 * 3600.0

        /** A new battery may need a moment until its final step is reported. */
        const val AFTER_INSERT = 6 * 3600.0

        /** Only the latest batteries count (other brand, other backlight habits). */
        const val MEMORY = 3

        /** Without contact to the pump for longer than this there is no current value. */
        const val MAX_STALENESS = 24 * 3600.0
    }
}
