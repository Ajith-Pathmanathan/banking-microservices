package com.banking.iam.common;

import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;

import java.util.stream.Stream;

import static org.assertj.core.api.Assertions.assertThat;

class StrongPasswordValidatorTest {

    private final StrongPasswordValidator validator = new StrongPasswordValidator();

    @ParameterizedTest(name = "{0}")
    @MethodSource("validPasswords")
    void isValid_whenAllRulesAreMet_thenAccepts(String reason, String password) {
        assertThat(validator.isValid(password, null)).as(reason).isTrue();
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("invalidPasswords")
    void isValid_whenOneRuleIsBroken_thenRejects(String reason, String password) {
        assertThat(validator.isValid(password, null)).as(reason).isFalse();
    }

    static Stream<Arguments> validPasswords() {
        return Stream.of(
                Arguments.of("exactly 12 characters", "Aa1!aaaaaaaa"),
                Arguments.of("exactly 72 bytes", "Aa1!" + "a".repeat(68)),
                Arguments.of("letter with accent", "Corr\u00e9ct-Ho42")
        );
    }

    static Stream<Arguments> invalidPasswords() {
        return Stream.of(
                Arguments.of("only 11 characters", "Aa1!aaaaaaa"),
                Arguments.of("73 bytes", "Aa1!" + "a".repeat(69)),
                Arguments.of("39 characters but 74 bytes", "Aa1!" + "\u00e9".repeat(35)),
                Arguments.of("no upper-case letter", "aa1!aaaaaaaa"),
                Arguments.of("no lower-case letter", "AA1!AAAAAAAA"),
                Arguments.of("no digit", "Aaa!aaaaaaaa"),
                Arguments.of("no special character", "Aa11aaaaaaaa"),
                Arguments.of("a space is not a special character", "Correct Ho42"),
                Arguments.of("no value", null)
        );
    }
}
