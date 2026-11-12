package edu.campus.lab.booking;

public interface ReservationRepository {
    /**
     * Checks for overlap on the same equipment and saves in one atomic operation.
     *
     * @return true if saved, false if an existing reservation overlaps
     */
    boolean saveIfAvailable(Reservation reservation);
}
