package org.christersson.uwmedia

import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.Base64

/**
 * The tracker's own steps (spec §10.267) against the Python of
 * `spike/android-follow/vittrack_ort.py`, which was checked against
 * OpenCV's tracker: the cut-out, the resize and the normalising, and the
 * box kept inside the picture. The fixture (`vittrack_steps.json`) is
 * the Python's answers on a picture of noise; the model is not needed.
 */
class VitTrackerStepsTest {
    private val fixture = JSONObject(
        javaClass.classLoader!!.getResource("vittrack_steps.json")!!.readText(),
    )
    private val width = fixture.getInt("width")
    private val height = fixture.getInt("height")
    private val rgb = Base64.getDecoder().decode(fixture.getString("rgb"))

    private fun ints(array: org.json.JSONArray) = IntArray(array.length()) { array.getInt(it) }

    @Test
    fun cutOutAndBlobAsPython() {
        val cases = fixture.getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val box = ints(case.getJSONArray("box"))
            val (crop, size) = VitTracker.crop(rgb, width, height, box, case.getInt("factor"))
            assertEquals("size of case $i", case.getInt("size"), size)
            val blob = VitTracker.blob(crop, size, case.getInt("side"))
            assertEquals("sum of case $i", case.getDouble("sum"), blob.sumOf { it.toDouble() }, 0.05)
            val at = case.getJSONArray("at")
            val values = case.getJSONArray("values")
            for (k in 0 until at.length()) {
                assertEquals(
                    "case $i value ${at.getInt(k)}",
                    values.getDouble(k),
                    blob[at.getInt(k)].toDouble(),
                    1e-4,
                )
            }
        }
    }

    @Test
    fun boxKeptInsideAsPython() {
        val clips = fixture.getJSONArray("clips")
        for (i in 0 until clips.length()) {
            val clip = clips.getJSONObject(i)
            assertArrayEquals(
                ints(clip.getJSONArray("out")),
                VitTracker.clip(ints(clip.getJSONArray("box")), width, height),
            )
        }
    }
}
