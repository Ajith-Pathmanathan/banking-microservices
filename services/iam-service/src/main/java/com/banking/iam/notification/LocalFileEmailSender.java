package com.banking.iam.notification;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;

@Component
@Profile("local")
public class LocalFileEmailSender implements EmailSender {
    private static final Logger log = LoggerFactory.getLogger(LocalFileEmailSender.class);

    @Override
    public void sendEmailVerification(UUID userId, String token) {
        Path filePath = Path.of("target", "local-mail", userId + ".txt");
        try {
            Files.createDirectories(filePath.getParent());
            Files.writeString(filePath, token);
        } catch (IOException e) {
            throw new UncheckedIOException("Could not write the local mail file", e);
        }
    }

    @Override
    public void sendDuplicateRegistrationNotice(UUID userId) {
        log.info("Email stub kind=duplicate_registration user_id={}", userId);
    }
}

