// SPDX-License-Identifier: GPL-3.0-or-later
// Report for the doctor: one A4 page as PDF, made on the phone. Nothing is uploaded; the user
// shares, prints or saves the file.
package de.sgitaize.openminipump

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import de.sgitaize.minimedkit.GlucoseReport
import de.sgitaize.minimedkit.GlucoseStatistics
import java.io.File
import java.io.OutputStream
import java.time.Instant
import java.time.ZoneId
import kotlin.math.roundToInt

/** Median and usual spread by time of day, over the target range. Drawn the same on screen and on paper. */
class TypicalDayChart(private val slots: List<GlucoseStatistics.Slot>, private val low: Int, private val high: Int, private val mmol: Boolean) {
    /** [unit]: size of one dp (screen) or point (paper) in pixels. */
    fun draw(canvas: Canvas, area: RectF, unit: Float, label: Int, grid: Int) {
        val top = maxOf(250.0, (slots.maxOfOrNull { it.upper } ?: 0.0) + 20)
        val plot = RectF(area.left, area.top + 5 * unit, area.right - 32 * unit, area.bottom - 16 * unit)
        fun x(minute: Int) = plot.left + plot.width() * minute / 1440f
        fun y(v: Double) = (plot.bottom - plot.height() * (v - BOTTOM) / (top - BOTTOM)).toFloat()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = label; textSize = 10 * unit }

        paint.color = RANGE
        canvas.drawRect(plot.left, y(high.toDouble()), plot.right, y(low.toDouble()), paint)
        paint.color = grid
        paint.strokeWidth = 0.6f * unit
        for (v in listOf(low, high, 250).distinct()) {
            canvas.drawLine(plot.left, y(v.toDouble()), plot.right, y(v.toDouble()), paint)
            canvas.drawText(Units.format(v, mmol), plot.right + 5 * unit, y(v.toDouble()) + 3.5f * unit, text)
        }
        for (hour in 0..24 step 6) {
            val s = "%02d".format(hour)
            val w = text.measureText(s)
            canvas.drawLine(x(hour * 60), plot.top, x(hour * 60), plot.bottom, paint)
            canvas.drawText(s, (x(hour * 60) - w / 2).coerceIn(plot.left, plot.right - w / 2), plot.bottom + 12 * unit, text)
        }
        if (slots.size < 2) return
        val band = Path().apply {
            slots.forEachIndexed { i, p -> if (i == 0) moveTo(x(p.minute), y(p.upper)) else lineTo(x(p.minute), y(p.upper)) }
            for (p in slots.reversed()) lineTo(x(p.minute), y(p.lower))
            close()
        }
        paint.color = SPREAD
        canvas.drawPath(band, paint)
        paint.color = MEDIAN
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 2.5f * unit
        paint.strokeJoin = Paint.Join.ROUND
        paint.strokeCap = Paint.Cap.ROUND
        canvas.drawPath(Path().apply { slots.forEachIndexed { i, p -> if (i == 0) moveTo(x(p.minute), y(p.median)) else lineTo(x(p.minute), y(p.median)) } }, paint)
    }

    private companion object {
        const val BOTTOM = 40.0
        const val RANGE = 0x1F2E9E4F
        const val SPREAD = 0x381E6FD9
        const val MEDIAN = 0xFF1E6FD9.toInt()
    }
}

/** The page itself, always light and in the standard look: it is made for paper. */
class ReportPage(
    private val report: GlucoseReport,
    /** First stored value; later than the start of the period if the app has not run long enough. */
    private val firstValue: Instant?,
    private val name: String,
    private val low: Int,
    private val high: Int,
    private val mmol: Boolean,
    private val created: Instant,
) {
    private val s = report.statistics
    private fun tr(german: String, vararg args: Any) = L10n.tr(german, *args)
    private fun glucose(v: Double) = Units.format(v.roundToInt(), mmol) + " " + Units.label(mmol)
    private fun shortDay(t: Instant) = Formats.date(t, "dMMM")

    private enum class Align { LEFT, CENTER, RIGHT }

    private fun paint(size: Float, bold: Boolean, color: Int) = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
        textSize = size
        this.color = color
        typeface = if (bold) Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD) else Typeface.SANS_SERIF
    }

    /** One line with its baseline at [y]; shrinks a little and is cut off if it does not fit. */
    private fun Canvas.text(text: String, x: Float, y: Float, size: Float, width: Float, bold: Boolean = false, color: Int = Color.BLACK, align: Align = Align.LEFT) {
        val p = paint(size, bold, color)
        while (p.measureText(text) > width && p.textSize > size * 0.65f) p.textSize -= 0.25f
        val t = TextUtils.ellipsize(text, p, width, TextUtils.TruncateAt.END).toString()
        val w = p.measureText(t)
        drawText(t, when (align) { Align.LEFT -> x; Align.CENTER -> x + (width - w) / 2; Align.RIGHT -> x + width - w }, y, p)
    }

    /** Several lines from [y] on; returns the height. */
    private fun Canvas.paragraph(text: String, x: Float, y: Float, size: Float, width: Float, color: Int): Float {
        val l = StaticLayout.Builder.obtain(text, 0, text.length, paint(size, false, color), width.toInt()).setAlignment(Layout.Alignment.ALIGN_NORMAL).build()
        save()
        translate(x, y)
        l.draw(this)
        restore()
        return l.height.toFloat()
    }

    private fun Canvas.box(r: RectF, color: Int, radius: Float) = drawRoundRect(r, radius, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color })

    fun draw(c: Canvas) {
        c.drawColor(Color.WHITE)
        var y = MARGIN + 20
        c.text(tr("Glukosebericht"), LEFT, y, 24f, WIDTH * 0.6f, bold = true)
        if (name.isNotEmpty()) c.text(name, LEFT + WIDTH * 0.6f, y, 13f, WIDTH * 0.4f, bold = true, align = Align.RIGHT)
        y += 19
        c.text(tr("%s bis %s", Formats.longDay(report.from), Formats.longDay(report.to)) + " · " + tr("%d Tage", report.days), LEFT, y, 12f, WIDTH)
        y += 16
        c.text(
            if (firstValue != null && firstValue > report.from.plusSeconds(86400)) tr("Werte liegen erst seit dem %s vor.", Formats.longDay(firstValue))
            else tr("Für diesen Zeitraum liegen %d %% der Sensorwerte vor.", s.coverage),
            LEFT, y, 11f, WIDTH, color = GREY,
        )
        y += 18

        val figures = listOf(
            Triple(tr("Im Zielbereich"), "${s.inRange} %", tr("%s bis %s", Units.format(low, mmol), Units.format(high, mmol) + " " + Units.label(mmol))),
            Triple(tr("Mittelwert"), Units.format(s.mean.roundToInt(), mmol), Units.label(mmol)),
            Triple(tr("GMI (geschätzter HbA1c)"), L10n.number(s.gmi, 1) + " %", tr("aus dem Mittelwert")),
            Triple(tr("Insulin pro Tag"), s.insulin?.let { Units.insulin(it.total, 1) } ?: "–", s.carbs?.let { tr("%d g Kohlenhydrate", it.roundToInt()) } ?: ""),
        )
        val w = (WIDTH - 30) / 4
        figures.forEachIndexed { i, (title, value, detail) ->
            val x = LEFT + i * (w + 10)
            c.box(RectF(x, y, x + w, y + 66), 0xFFF3F5F6.toInt(), 8f)
            c.text(title, x + 10, y + 18, 9f, w - 20, color = GREY)
            c.text(value, x + 10, y + 41, 21f, w - 20, bold = true)
            c.text(detail, x + 10, y + 56, 9f, w - 20, color = GREY)
        }
        y += 66 + 26

        c.text(tr("Zeit im Zielbereich"), LEFT, y, 13f, WIDTH, bold = true)
        y += 8
        rangeBar(c, RectF(LEFT, y, LEFT + WIDTH, y + 12))
        y += 26
        c.text(tr("%d %% unter %s", s.below, Units.format(low, mmol)), LEFT, y, 10.5f, WIDTH / 3, bold = true, color = LOW)
        c.text(tr("%d %% im Zielbereich", s.inRange), LEFT + WIDTH / 3, y, 10.5f, WIDTH / 3, bold = true, color = IN_RANGE, align = Align.CENTER)
        c.text(tr("%d %% über %s", s.above, Units.format(high, mmol)), LEFT + WIDTH * 2 / 3, y, 10.5f, WIDTH / 3, bold = true, color = HIGH, align = Align.RIGHT)
        y += 28

        if (s.typicalDay.size > 3) {
            c.text(tr("Typischer Tag"), LEFT, y, 13f, WIDTH, bold = true)
            y += 6
            TypicalDayChart(s.typicalDay, low, high, mmol).draw(c, RectF(LEFT, y, LEFT + WIDTH, y + 240), 1f, GREY, 0xFFD5D9DC.toInt())
            y += 246
            y += c.paragraph(tr("Die Linie zeigt den mittleren Verlauf. In der Fläche liegt die Hälfte der Werte zu dieser Uhrzeit."), LEFT, y, 9f, WIDTH, GREY)
            y += 26
        }

        val half = (WIDTH - 24) / 2
        if (report.parts.isEmpty()) lows(c, LEFT, y, half) else {
            comparison(c, LEFT, y, half)
            lows(c, LEFT + half + 24, y, half)
        }

        var f = HEIGHT - MARGIN - 34
        c.drawLine(LEFT, f, LEFT + WIDTH, f, Paint().apply { color = 0xFFD5D9DC.toInt(); strokeWidth = 0.7f })
        f += 6
        f += c.paragraph(tr("Ein Tief zählt, wenn der Wert mindestens 15 Minuten unter der Grenze liegt. Der GMI ersetzt keinen Laborwert."), LEFT, f, 9f, WIDTH, GREY)
        c.paragraph(tr("Erstellt mit iPump-mini am %s. Kein Medizinprodukt, keine Therapieempfehlung.", Formats.longDay(created)), LEFT, f + 2, 9f, WIDTH, GREY)
    }

    private fun rangeBar(c: Canvas, r: RectF) {
        val parts = listOf(s.below to 0xFFD32F2F.toInt(), s.inRange to 0xFF2E9E4F.toInt(), s.above to 0xFFE08A00.toInt()).filter { it.first > 0 }
        c.save()
        c.clipPath(Path().apply { addRoundRect(r, 6f, 6f, Path.Direction.CW) })
        var x = r.left
        val width = r.width() - 2 * (parts.size - 1)
        for ((percent, color) in parts) {
            val w = width * percent / 100
            c.drawRect(x, r.top, x + w, r.bottom, Paint().apply { this.color = color })
            x += w + 2
        }
        c.restore()
    }

    private fun comparison(c: Canvas, x: Float, top: Float, width: Float) {
        c.text(tr("Vergleich"), x, top, 13f, width, bold = true)
        var y = top + 17
        val a = width * 0.4f
        val b = width * 0.3f
        fun row(size: Float, color: Int, bold: Boolean, vararg cells: String) {
            c.text(cells[0], x, y, size, a - 4, color = color)
            c.text(cells[1], x + a, y, size, b - 4, bold = bold, color = color, align = Align.RIGHT)
            c.text(cells[2], x + a + b, y, size, width - a - b, color = color, align = Align.RIGHT)
            y += 16
        }
        row(9f, GREY, false, tr("Zeitraum"), tr("Im Zielbereich"), tr("Mittelwert"))
        for (p in report.parts) {
            row(10.5f, Color.BLACK, true, "${shortDay(p.from)} – ${shortDay(p.to)}", p.statistics?.let { "${it.inRange} %" } ?: "–", p.statistics?.let { glucose(it.mean) } ?: "–")
        }
    }

    private fun lows(c: Canvas, x: Float, top: Float, width: Float) {
        c.text(tr("Tiefs unter %s", Units.format(low, mmol)), x, top, 13f, width, bold = true)
        var y = top + 17
        fun row(title: String, value: String) {
            c.text(title, x, y, 11f, width * 0.68f)
            c.text(value, x + width * 0.68f, y, 11f, width * 0.32f, bold = true, align = Align.RIGHT)
            y += 16
        }
        row(tr("Insgesamt"), "${report.lows.size}")
        row(tr("Nachts (0 bis 6 Uhr)"), "${report.nightLows}")
        row(tr("Tagsüber"), "${report.dayLows}")
        report.longestLow?.let {
            row(tr("Längstes Tief"), tr("%d Min.", it.minutes))
            row(tr("Niedrigster Wert"), glucose(report.lows.minOf { l -> l.lowest }.toDouble()))
        }
    }

    /** Text and curves stay sharp when printed. */
    fun writePdf(out: OutputStream) {
        val doc = PdfDocument()
        try {
            val page = doc.startPage(PdfDocument.PageInfo.Builder(WIDTH_PT, HEIGHT_PT, 1).create())
            draw(page.canvas)
            doc.finishPage(page)
            doc.writeTo(out)
        } finally {
            doc.close()
        }
    }

    companion object {
        /** A4 in points. */
        const val WIDTH_PT = 595
        const val HEIGHT_PT = 842
        private const val HEIGHT = HEIGHT_PT.toFloat()
        private const val MARGIN = 40f
        private const val LEFT = MARGIN
        private const val WIDTH = WIDTH_PT - 2 * MARGIN
        private const val GREY = 0xFF5F6569.toInt()
        private const val LOW = 0xFFB3261E.toInt()
        private const val IN_RANGE = 0xFF1B6E3A.toInt()
        private const val HIGH = 0xFF9A5B00.toInt()
    }
}

/** The PDF lies in the cache only as long as it is needed for sharing. */
object ReportFile {
    private fun folder(context: Context) = File(context.cacheDir, "report")

    fun name(date: Instant): String = "${L10n.tr("Glukosebericht")} ${date.atZone(ZoneId.systemDefault()).toLocalDate()}.pdf"

    fun write(context: Context, page: ReportPage, date: Instant): File {
        clear(context)
        val file = File(folder(context).apply { mkdirs() }, name(date))
        file.outputStream().use(page::writePdf)
        return file
    }

    fun clear(context: Context) {
        folder(context).deleteRecursively()
    }
}
