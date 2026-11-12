package edu.campus.lab.booking;

import java.time.Duration;
import java.time.Instant;

public final class StandardReservationPolicy implements ReservationPolicy {
    private static final Duration MIN_LEAD_TIME = Duration.ofMinutes(30);
    private static final Duration MAX_DURATION = Duration.ofHours(2);

    @Override
    public void validate(Reservation reservation, Instant now) {
        if (Duration.between(now, reservation.startAt()).compareTo(MIN_LEAD_TIME) < 0) {
            throw new IllegalArgumentException("Book at least 30 minutes in advance");
        }
        Duration duration = Duration.between(reservation.startAt(), reservation.endAt());
        if (duration.compareTo(MAX_DURATION) > 0) {
            throw new IllegalArgumentException("Reservations may last at most two hours");
        }
    }
}
