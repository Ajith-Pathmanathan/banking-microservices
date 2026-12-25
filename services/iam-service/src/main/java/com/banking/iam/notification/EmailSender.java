package com.banking.iam.notification;

import java.util.UUID;

public interface EmailSender {
    void sendEmailVerification(UUID userId);

    void sendDuplicateRegistrationNotice(UUID userId);
}
