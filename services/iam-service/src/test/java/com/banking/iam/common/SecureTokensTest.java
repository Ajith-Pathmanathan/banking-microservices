package com.banking.iam.common;

import static org.assertj.core.api.Assertions.assertThat;

import java.util.HashSet;
import java.util.Set;
import org.junit.jupiter.api.Test;

class SecureTokensTest {

    @Test
    void generate_whenCalled_thenReturns43UrlSafeCharacters() {
        assertThat(SecureTokens.generate()).matches("[A-Za-z0-9_-]{43}");
    }

    @Test
    void generate_whenCalledManyTimes_thenNeverRepeats() {
        Set<String> tokens = new HashSet<>();
        for (int i = 0; i < 1_000; i++) {
            tokens.add(SecureTokens.generate());
        }
        assertThat(tokens).hasSize(1_000);
    }

    @Test
    void sha256Hex_whenTokenIsKnown_thenReturnsKnownHash() {
        assertThat(SecureTokens.sha256Hex("A".repeat(43)))
                .isEqualTo("0f007385b6f9d4b7eeb2748605afe1a984a0a3bfa3f014d09e2a784ce9e5cd1a");
    }
}