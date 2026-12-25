package com.banking.iam.notification;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Component;

import java.util.UUID;

@Component
public class LoggingEmailSender implements EmailSender {
    private static final Logger log = LoggerFactory.getLogger(LoggingEmailSender.class);

    @Override
    public void sendEmailVerification(UUID userId) {
        log.info("Email stub kind=email_verification user_id={}", userId);
    }

    @Override
    public void sendDuplicateRegistrationNotice(UUID userId) {
        log.info("Email stub kind=duplicate_registration user_id={}", userId);    }
}
