package com.banking.iam.verification;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.time.Instant;
import java.util.Optional;
import java.util.UUID;

public interface EmailVerificationTokenRepository extends JpaRepository<EmailVerificationToken, UUID> {
    Optional<EmailVerificationToken> findByTokenHash(String tokenHash);

    @Modifying
    @Query("UPDATE EmailVerificationToken evt set evt.usedAt = :now WHERE evt.tokenHash=:tokenHash AND evt.usedAt IS NULL AND evt.expiresAt>:now")
    int markUsed(@Param("tokenHash") String tokenHash, @Param("now") Instant now);
}
