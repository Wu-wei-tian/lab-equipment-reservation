package edu.campus.lab.booking;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import org.junit.jupiter.api.Test;

final class ReservationServiceTest {
    private static final Instant NOW = Instant.parse("2026-11-12T01:00:00Z");
    private static final Instant START = NOW.plus(Duration.ofMinutes(30));
    private static final Instant END = START.plus(Duration.ofHours(2));

    private final ReservationService service = new ReservationService(
            new StandardReservationPolicy(),
            new InMemoryReservationRepository(),
            Clock.fixed(NOW, ZoneOffset.UTC));

    @Test
    void acceptsExactLeadTimeAndDurationLimits() {
        Reservation saved = service.create(1, 11, START, END);
        assertEquals(START, saved.startAt());
        assertEquals(END, saved.endAt());
    }

    @Test
    void rejectsEarlyStartAndExcessiveDuration() {
        assertThrows(IllegalArgumentException.class,
                () -> service.create(1, 11, START.minusSeconds(1), START));
        assertThrows(IllegalArgumentException.class,
                () -> service.create(1, 11, START, END.plusSeconds(1)));
    }

    @Test
    void rejectsInvalidInterval() {
        assertThrows(IllegalArgumentException.class, () -> service.create(1, 11, START, START));
    }

    @Test
    void rejectsOverlapAndAcceptsAdjacentSlotsAndOtherEquipment() {
        service.create(1, 11, START, END);
        assertThrows(ReservationConflictException.class,
                () -> service.create(1, 12, END.minusSeconds(1), END.plusSeconds(1)));
        service.create(1, 12, END, END.plusSeconds(60));
        service.create(2, 12, START, END);
    }

    @Test
    void allowsOnlyOneOfTwoSimultaneousRequestsForTheSameSlot() throws Exception {
        ExecutorService executor = Executors.newFixedThreadPool(2);
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch start = new CountDownLatch(1);
        try {
            Future<Integer> first = executor.submit(() -> tryBooking(ready, start, 11));
            Future<Integer> second = executor.submit(() -> tryBooking(ready, start, 12));
            assertTrue(ready.await(5, TimeUnit.SECONDS));
            start.countDown();
            assertEquals(1, first.get(5, TimeUnit.SECONDS) + second.get(5, TimeUnit.SECONDS));
        } finally {
            executor.shutdownNow();
        }
    }

    private int tryBooking(CountDownLatch ready, CountDownLatch start, long userId)
            throws InterruptedException {
        ready.countDown();
        start.await();
        try {
            service.create(1, userId, START, END);
            return 1;
        } catch (ReservationConflictException conflict) {
            return 0;
        }
    }
}
