package com.banking.iam.notification;

import java.util.UUID;

public interface EmailSender {
    void sendEmailVerification(UUID userId, String token);

    void sendDuplicateRegistrationNotice(UUID userId);
}
