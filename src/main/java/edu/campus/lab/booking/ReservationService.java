package edu.campus.lab.booking;

import java.time.Clock;
import java.time.Instant;
import java.util.Objects;
import java.util.UUID;

public final class ReservationService {
    private final ReservationPolicy policy;
    private final ReservationRepository repository;
    private final Clock clock;

    public ReservationService(ReservationPolicy policy, ReservationRepository repository, Clock clock) {
        this.policy = Objects.requireNonNull(policy, "policy");
        this.repository = Objects.requireNonNull(repository, "repository");
        this.clock = Objects.requireNonNull(clock, "clock");
    }

    public Reservation create(long equipmentId, long userId, Instant startAt, Instant endAt) {
        Reservation reservation = new Reservation(UUID.randomUUID(), equipmentId, userId, startAt, endAt);
        policy.validate(reservation, clock.instant());
        if (!repository.saveIfAvailable(reservation)) {
            throw new ReservationConflictException(equipmentId);
        }
        return reservation;
    }
}
