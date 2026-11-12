package edu.campus.lab.booking;

import java.util.ArrayList;
import java.util.List;

public final class InMemoryReservationRepository implements ReservationRepository {
    private final List<Reservation> reservations = new ArrayList<>();

    @Override
    public synchronized boolean saveIfAvailable(Reservation reservation) {
        for (Reservation existing : reservations) {
            if (existing.equipmentId() == reservation.equipmentId()
                    && existing.startAt().isBefore(reservation.endAt())
                    && reservation.startAt().isBefore(existing.endAt())) {
                return false;
            }
        }
        reservations.add(reservation);
        return true;
    }
}
