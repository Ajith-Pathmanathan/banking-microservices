package com.banking.iam.verification;

import com.banking.iam.common.SecureTokens;
import com.banking.iam.common.ServiceException;
import com.banking.iam.user.User;
import com.banking.iam.user.UserRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Duration;
import java.time.Instant;
import java.util.UUID;

@Service
public class EmailVerificationService {
    private final EmailVerificationTokenRepository emailVerificationTokenRepository;
    private final UserRepository userRepository;
    private static final Logger log = LoggerFactory.getLogger(EmailVerificationService.class);
    private static final Duration TOKEN_LIFETIME = Duration.ofHours(24);

    public EmailVerificationService(EmailVerificationTokenRepository emailVerificationTokenRepository, UserRepository userRepository) {
        this.emailVerificationTokenRepository = emailVerificationTokenRepository;
        this.userRepository = userRepository;
    }

    public String issueToken(UUID userId) {
        String token = SecureTokens.generate();
        emailVerificationTokenRepository.save(new EmailVerificationToken(userId, SecureTokens.sha256Hex(token), Instant.now().plus(TOKEN_LIFETIME)));
        return token;
    }

    @Transactional
    public void verify(String token) {
        String hashed = SecureTokens.sha256Hex(token);
        Instant now = Instant.now();
        int updatedRows = emailVerificationTokenRepository.markUsed(hashed, now);
        EmailVerificationToken emailVerificationToken = emailVerificationTokenRepository.findByTokenHash(hashed)
                .orElseThrow(() -> new InvalidVerificationTokenException(InvalidVerificationTokenException.Reason.UNKNOWN));
        if (updatedRows == 0) {
            InvalidVerificationTokenException.Reason reason = (emailVerificationToken.getUsedAt() != null)
                    ? InvalidVerificationTokenException.Reason.USED
                    : InvalidVerificationTokenException.Reason.EXPIRED;
            throw new InvalidVerificationTokenException(reason);
        }
        User user = userRepository.findById(emailVerificationToken.getUserId())
                .orElseThrow(() -> new ServiceException("user not found"));
        user.verifyEmail();
        log.info("Email verified user_id={}", user.getId());

    }
}
