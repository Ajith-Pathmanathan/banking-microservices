package com.banking.iam.user;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.util.Optional;
import java.util.UUID;

public interface UserRepository extends JpaRepository<User, UUID> {
    @Query("SELECT u.id FROM User u WHERE lower(u.email)=lower(:email) ")
    Optional<UUID> findIdByEmail(@Param("email") String email);
}
