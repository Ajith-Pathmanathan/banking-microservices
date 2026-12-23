package com.banking.iam.user;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.util.UUID;

public interface UserRepository extends JpaRepository<User, UUID> {
    @Query("SELECT count(u)>0 FROM User u WHERE lower(u.email)=lower(:email) ")
    boolean existsByEmail(@Param("email") String email);
}
