package com.banking.iam.registration;

import com.banking.iam.notification.EmailSender;
import com.banking.iam.user.User;
import com.banking.iam.user.UserRepository;
import org.hibernate.exception.ConstraintViolationException;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;

import java.util.Locale;

@Service
public class RegistrationService {
    private final PasswordEncoder passwordEncoder;
    private final UserRepository userRepository;
    private final EmailSender emailSender;

    private static final String EMAIL_CONSTRAINT = "uq_users_email";

    public RegistrationService(PasswordEncoder passwordEncoder, UserRepository userRepository, EmailSender emailSender) {
        this.passwordEncoder = passwordEncoder;
        this.userRepository = userRepository;
        this.emailSender = emailSender;

    }

    public RegisterResponse register(RegisterRequest registerRequest) {
        String passwordHash = passwordEncoder.encode(registerRequest.password());
        String email = registerRequest.email().toLowerCase(Locale.ROOT);
        userRepository.findIdByEmail(email)
                .ifPresentOrElse(emailSender::sendDuplicateRegistrationNotice,
                        () -> createUser(registerRequest, passwordHash, email));

        return RegisterResponse.pending(registerRequest.email());
    }

    private void createUser(RegisterRequest registerRequest, String passwordHash, String email) {
        User user;
        try {
            user = new User(email, passwordHash, registerRequest.firstName(),
                    registerRequest.lastName(), registerRequest.phoneNumber(), registerRequest.dateOfBirth());
            user = userRepository.saveAndFlush(user);
        } catch (DataIntegrityViolationException e) {
            if (!isEmailConflict(e)) {
                throw e;
            }
            userRepository.findIdByEmail(email).ifPresent(emailSender::sendDuplicateRegistrationNotice);
            return;
        }
        emailSender.sendEmailVerification(user.getId());
    }

    private boolean isEmailConflict(DataIntegrityViolationException e) {
        return e.getCause() instanceof ConstraintViolationException cve && EMAIL_CONSTRAINT.equals(cve.getConstraintName());
    }
}
