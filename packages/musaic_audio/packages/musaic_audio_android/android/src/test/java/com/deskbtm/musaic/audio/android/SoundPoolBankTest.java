package com.deskbtm.musaic.audio.android;

import static org.junit.Assert.*;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import org.junit.Test;

public final class SoundPoolBankTest {
    private final FakeOutput output = new FakeOutput();
    private final SoundPoolBank bank = new SoundPoolBank(output);
    private final List<String> replies = new ArrayList<>();

    private void prepare(String owner, String asset) {
        bank.prepare(owner, asset, 2, error -> replies.add(owner + (error == null ? ":ready" : ":error")));
    }

    @Test public void simultaneousOwnersShareDecodingAndReleaseOnlyTheirStreams() {
        prepare("a", "tick");
        prepare("b", "tick");
        assertEquals(1, output.opens.size());
        output.opened(0, 50);
        bank.decoded(50, 0);
        assertEquals(Arrays.asList("a:ready", "b:ready"), replies);
        assertEquals(SoundPoolBank.Start.PLAYING, bank.play("a", .25f));
        bank.play("b", 1f);
        bank.play("a", .5f);
        bank.play("a", .5f);
        assertEquals(Arrays.asList(1), output.stops);
        bank.release("a");
        assertEquals(Arrays.asList(1, 4, 3), output.stops);
        assertTrue(output.unloads.isEmpty());
        assertEquals(SoundPoolBank.Start.PLAYING, bank.play("b", .5f));
        bank.release("b");
        bank.release("b");
        assertEquals(Arrays.asList(50), output.unloads);
        assertTrue(bank.isEmpty());
    }

    @Test public void lastReleaseCancelsFileOpenAndIgnoresLateHandoff() {
        prepare("old", "tick");
        bank.release("old");
        prepare("new", "tick");
        assertEquals(1, output.cancellations);
        output.opened(0, 101);
        assertEquals(0, output.loads);
        output.opened(1, 102);
        bank.decoded(102, 0);
        assertEquals(Arrays.asList("old:error", "new:ready"), replies);
    }

    @Test public void releaseDuringDecodeDoesNotStrandSurvivingOwner() {
        prepare("a", "tick");
        prepare("b", "tick");
        output.opened(0, 10);
        bank.release("a");
        bank.decoded(10, 0);
        assertEquals(Arrays.asList("a:error", "b:ready"), replies);
        bank.release("b");
        bank.decoded(10, 0);
        assertEquals(2, replies.size());
    }

    @Test public void openAndDecodeFailuresReachAllWaitersAndAllowRetry() {
        prepare("a", "tick");
        prepare("b", "tick");
        output.opens.get(0).finish(null, new IOException("unreadable"));
        assertTrue(bank.isEmpty());
        prepare("a", "tick");
        output.opened(1, 0);
        assertTrue(bank.isEmpty());
        prepare("a", "tick");
        prepare("b", "tick");
        output.opened(2, 80);
        bank.decoded(80, 1);
        bank.decoded(80, 0);
        assertEquals(Arrays.asList("a:error", "b:error", "a:error", "a:error", "b:error"), replies);
        assertEquals(Arrays.asList(80), output.unloads);
        prepare("b", "tick");
        output.opened(3, 81);
        bank.decoded(81, 0);
        assertEquals(SoundPoolBank.Start.PLAYING, bank.play("b", 1));
    }

    @Test public void consecutiveRejectionsEvictOnlyTheFailedSample() {
        prepare("a", "tick");
        prepare("b", "other");
        output.opened(0, 71);
        output.opened(1, 72);
        bank.decoded(71, 0);
        bank.decoded(72, 0);
        output.reject = true;
        assertEquals(SoundPoolBank.Start.REJECTED, bank.play("a", 1));
        output.reject = false;
        assertEquals(SoundPoolBank.Start.PLAYING, bank.play("a", 1));
        output.reject = true;
        assertEquals(SoundPoolBank.Start.REJECTED, bank.play("a", 1));
        assertEquals(SoundPoolBank.Start.NEEDS_PREPARE, bank.play("a", 1));
        assertEquals(Arrays.asList(71), output.unloads);
        output.reject = false;
        assertEquals(SoundPoolBank.Start.PLAYING, bank.play("b", 1));
        prepare("a", "tick");
        output.opened(2, 73);
        bank.decoded(73, 0);
        assertEquals(SoundPoolBank.Start.PLAYING, bank.play("a", 1));
    }

    @Test public void warmOwnerReusesReadySampleAndStopRetainsIt() {
        prepare("a", "tick");
        output.opened(0, 15);
        bank.decoded(15, 0);
        prepare("b", "tick");
        assertEquals(1, output.opens.size());
        assertEquals(Arrays.asList("a:ready", "b:ready"), replies);
        bank.play("a", 1);
        bank.play("b", 1);
        bank.stop("a");
        bank.stop("a");
        assertEquals(Arrays.asList(1), output.stops);
        assertTrue(output.unloads.isEmpty());
        assertEquals(SoundPoolBank.Start.PLAYING, bank.play("a", 1));
    }

    @Test public void releasingLastOwnerDuringDecodeIgnoresItsLateCallback() {
        prepare("a", "tick");
        output.opened(0, 12);
        bank.release("a");
        prepare("a", "tick");
        output.opened(1, 13);
        bank.decoded(12, 0);
        assertEquals(Arrays.asList("a:error"), replies);
        bank.decoded(13, 0);
        assertEquals(Arrays.asList("a:error", "a:ready"), replies);
        assertEquals(Arrays.asList(12), output.unloads);
    }

    @Test public void engineCloseFinishesEveryPendingReplyExactlyOnce() {
        prepare("a", "tick");
        prepare("a", "tick");
        prepare("b", "other");
        output.opened(0, 4);
        bank.close();
        bank.close();
        output.opened(1, 9);
        bank.decoded(4, 0);
        assertEquals(Arrays.asList("a:error", "a:error", "b:error"), replies);
        assertTrue(bank.isEmpty());
        assertEquals(1, output.loads);
    }

    private static final class FakeOutput implements SoundPoolBank.Output {
        final List<SoundPoolBank.Opened> opens = new ArrayList<>();
        final List<Integer> stops = new ArrayList<>();
        final List<Integer> unloads = new ArrayList<>();
        int loads, streams, cancellations;
        boolean reject;
        public Runnable open(String asset, SoundPoolBank.Opened response) {
            opens.add(response);
            return () -> cancellations++;
        }
        void opened(int index, int soundId) {
            opens.get(index).finish(() -> { loads++; return soundId; }, null);
        }
        public int play(int soundId, float volume) { return reject ? 0 : ++streams; }
        public void stop(int stream) { stops.add(stream); }
        public void unload(int sample) { unloads.add(sample); }
    }
}
