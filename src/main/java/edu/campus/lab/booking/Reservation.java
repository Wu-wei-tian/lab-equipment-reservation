package edu.campus.lab.booking;

import java.time.Instant;
import java.util.Objects;
import java.util.UUID;

public record Reservation(
        UUID id, long equipmentId, long userId, Instant startAt, Instant endAt) {
    public Reservation {
        Objects.requireNonNull(id, "id");
        Objects.requireNonNull(startAt, "startAt");
        Objects.requireNonNull(endAt, "endAt");
        if (equipmentId <= 0 || userId <= 0) {
            throw new IllegalArgumentException("Equipment and user IDs must be positive");
        }
        if (!startAt.isBefore(endAt)) {
            throw new IllegalArgumentException("Start must be before end");
        }
    }
}
