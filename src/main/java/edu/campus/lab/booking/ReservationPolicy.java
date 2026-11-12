package edu.campus.lab.booking;

import java.time.Instant;

public interface ReservationPolicy {
    void validate(Reservation reservation, Instant now);
}
