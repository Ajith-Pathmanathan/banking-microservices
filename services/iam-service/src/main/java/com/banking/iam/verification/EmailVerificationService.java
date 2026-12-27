package com.banking.iam.verification;

import com.banking.iam.common.SecureTokens;
import org.springframework.stereotype.Service;

import java.time.Duration;
import java.time.Instant;
import java.util.UUID;

@Service
public class EmailVerificationService {
    private final EmailVerificationTokenRepository emailVerificationTokenRepository;
    private static final Duration TOKEN_LIFETIME = Duration.ofHours(24);

    public EmailVerificationService(EmailVerificationTokenRepository emailVerificationTokenRepository) {
        this.emailVerificationTokenRepository = emailVerificationTokenRepository;
    }

    public String issueToken(UUID userId) {
        String token = SecureTokens.generate();
        emailVerificationTokenRepository.save(new EmailVerificationToken(userId, SecureTokens.sha256Hex(token), Instant.now().plus(TOKEN_LIFETIME)));
        return token;
    }
}
