package org.christersson.uwmedia

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram

/**
 * A video sharpened after its colour (spec §10.273): the picture plus [amount] times its
 * difference from a blur, on the brightness only, as the desktop's ffmpeg does it (`unsharp`
 * 5 by 5 on the luma plane). The blur is two passes of [1 2 1] each way, the binomial 5 by 5
 * kernel, a Gaussian of sigma 1. Media3 has no sharpening of its own.
 */
@UnstableApi
class UnsharpEffect(private val amount: Float) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram =
        UnsharpShaderProgram(useHdr, amount)

    override fun isNoOp(inputWidth: Int, inputHeight: Int): Boolean = amount <= 0f
}

@UnstableApi
private class UnsharpShaderProgram(useHdr: Boolean, private val amount: Float) :
    BaseGlShaderProgram(useHdr, 1) {
    private val program: GlProgram
    private var texel = floatArrayOf(0f, 0f)

    init {
        try {
            program = GlProgram(VERTEX, FRAGMENT)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        program.setBufferAttribute(
            "aFramePosition",
            GlUtil.getNormalizedCoordinateBounds(),
            GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE,
        )
    }

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        texel = floatArrayOf(1f / inputWidth, 1f / inputHeight)
        return Size(inputWidth, inputHeight)
    }

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        try {
            program.use()
            program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            program.setFloatsUniform("uTexel", texel)
            program.setFloatUniform("uAmount", amount)
            program.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e, presentationTimeUs)
        }
    }

    override fun release() {
        super.release()
        try {
            program.delete()
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
    }

    private companion object {
        const val VERTEX = """
attribute vec4 aFramePosition;
varying vec2 vTexSamplingCoord;
void main() {
  gl_Position = aFramePosition;
  vTexSamplingCoord = aFramePosition.xy * 0.5 + 0.5;
}
"""

        // The 5 by 5 binomial blur (1 4 6 4 1 each way, over 256), the
        // difference from it in BT.709 brightness, added to each channel.
        const val FRAGMENT = """
precision highp float;
uniform sampler2D uTexSampler;
uniform vec2 uTexel;
uniform float uAmount;
varying vec2 vTexSamplingCoord;
void main() {
  float w[5];
  w[0] = 1.0; w[1] = 4.0; w[2] = 6.0; w[3] = 4.0; w[4] = 1.0;
  vec3 blur = vec3(0.0);
  for (int j = 0; j < 5; j++) {
    for (int i = 0; i < 5; i++) {
      vec2 at = vTexSamplingCoord + vec2(float(i - 2), float(j - 2)) * uTexel;
      blur += w[i] * w[j] * texture2D(uTexSampler, at).rgb;
    }
  }
  blur /= 256.0;
  vec4 pixel = texture2D(uTexSampler, vTexSamplingCoord);
  float detail = dot(pixel.rgb - blur, vec3(0.2126, 0.7152, 0.0722));
  gl_FragColor = vec4(clamp(pixel.rgb + uAmount * detail, 0.0, 1.0), pixel.a);
}
"""
    }
}
