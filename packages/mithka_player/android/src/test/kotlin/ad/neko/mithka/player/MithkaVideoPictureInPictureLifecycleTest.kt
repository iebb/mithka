package ad.neko.mithka.player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MithkaVideoPictureInPictureLifecycleTest {
    @Test
    fun activeStopWaitsForOsExitAndBlocksAnotherEntry() {
        val lifecycle = MithkaVideoPictureInPictureLifecycle()

        assertTrue(lifecycle.markEntered())
        assertTrue(lifecycle.requestStop())
        assertTrue(lifecycle.inPictureInPicture)
        assertTrue(lifecycle.stopRequested)
        assertTrue(lifecycle.blocksEntry)
        assertFalse(lifecycle.markEntered())

        assertEquals(
            MithkaVideoPictureInPictureExitDisposition.STOP,
            lifecycle.onPictureInPictureModeExited(activityStarted = true),
        )
        assertTrue(lifecycle.markStopped())
        assertFalse(lifecycle.inPictureInPicture)
        assertFalse(lifecycle.stopRequested)
        assertFalse(lifecycle.blocksEntry)
        assertTrue(lifecycle.markEntered())
    }

    @Test
    fun activeStopAlsoCompletesWhenResumeArrivesBeforeModeCallback() {
        val lifecycle = MithkaVideoPictureInPictureLifecycle()
        assertTrue(lifecycle.markEntered())
        assertTrue(lifecycle.requestStop())

        assertEquals(
            MithkaVideoPictureInPictureExitDisposition.STOP,
            lifecycle.onActivityResumed(stillInPictureInPicture = false),
        )
    }

    @Test
    fun ordinaryExitRestoresOnlyAfterActivityResumes() {
        val lifecycle = MithkaVideoPictureInPictureLifecycle()
        assertTrue(lifecycle.markEntered())

        assertEquals(
            MithkaVideoPictureInPictureExitDisposition.AWAIT_RESUME,
            lifecycle.onPictureInPictureModeExited(activityStarted = true),
        )
        assertEquals(
            MithkaVideoPictureInPictureExitDisposition.NONE,
            lifecycle.onActivityResumed(stillInPictureInPicture = true),
        )
        assertEquals(
            MithkaVideoPictureInPictureExitDisposition.RESTORE,
            lifecycle.onActivityResumed(stillInPictureInPicture = false),
        )
        assertTrue(lifecycle.markRestored())
        assertFalse(lifecycle.inPictureInPicture)
    }

    @Test
    fun inactiveStopDoesNotPoisonTheNextSession() {
        val lifecycle = MithkaVideoPictureInPictureLifecycle()

        assertFalse(lifecycle.requestStop())
        assertFalse(lifecycle.blocksEntry)
        assertTrue(lifecycle.markEntered())
    }
}
