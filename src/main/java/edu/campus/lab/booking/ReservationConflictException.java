package edu.campus.lab.booking;

public final class ReservationConflictException extends RuntimeException {
    public ReservationConflictException(long equipmentId) {
        super("Equipment " + equipmentId + " already has a reservation in this time slot");
    }
}
