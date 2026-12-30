package com.banking.iam.user;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.EnumSource;
import org.springframework.test.util.ReflectionTestUtils;

import java.time.LocalDate;

import static org.assertj.core.api.AssertionsForClassTypes.assertThat;

class UserTest {
    private static User createUser(UserStatus status) {
        User user = new User(
                "nimal.perera@example.com",
                "Test@1234",
                "Nimal",
                "Perera",
                "+94770000001",
                LocalDate.of(1995, 3, 14));
        ReflectionTestUtils.setField(user, "status", status);
        return user;
    }


    @Test
    public void verifyEmail_whenPending_thenActivatesUser() {
        User user = createUser(UserStatus.PENDING_VERIFICATION);
        user.verifyEmail();
        assertThat(user.getStatus()).isEqualTo(UserStatus.ACTIVE);
        assertThat(user.isEmailVerified()).isTrue();
    }

    @ParameterizedTest
    @EnumSource(value = UserStatus.class, names = {"ACTIVE", "SUSPENDED", "CLOSED"})
    public void verifyEmail_whenNotPending_thenKeepsStatus(UserStatus userStatus) {
        User user = createUser(userStatus);
        user.verifyEmail();
        assertThat(user.isEmailVerified()).isTrue();
        assertThat(user.getStatus()).isEqualTo(userStatus);
    }


}