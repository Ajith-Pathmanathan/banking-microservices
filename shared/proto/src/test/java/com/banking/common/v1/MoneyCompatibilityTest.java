package com.banking.common.v1;

import banking.common.v1.Money;
import com.banking.compat.v1.MoneyNext;
import com.google.protobuf.InvalidProtocolBufferException;
import org.junit.jupiter.api.Test;

import java.math.BigDecimal;

import static org.junit.jupiter.api.Assertions.*;

public class MoneyCompatibilityTest {
    private Money valueCheckBeforeAndAfter(MoneyNext sent) throws InvalidProtocolBufferException {
        byte[] bytes = sent.toByteArray();
        return Money.parseFrom(bytes);
    }

    @Test
    public void valueCheckBeforeAndAfter() throws InvalidProtocolBufferException {
        MoneyNext money = MoneyNext.newBuilder()
                .setAmount("1234.5600")
                .setCurrency("USD")
                .setDisplaySymbol("Rs")
                .build();
        Money roundTrip = valueCheckBeforeAndAfter(money);
        assertEquals("1234.5600", roundTrip.getAmount());
        assertEquals("USD", money.getCurrency());
        assertEquals(4, new BigDecimal(roundTrip.getAmount()).scale());
        assertEquals(0, new BigDecimal("1234.56").compareTo(new BigDecimal(roundTrip.getAmount())));
        assertFalse(roundTrip.getUnknownFields().asMap().isEmpty());
        assertTrue(roundTrip.getUnknownFields().hasField(3));
    }

    @Test
    void oldWriter_newReader_newFieldIsAbsent() throws Exception {
        Money old = Money.newBuilder()
                .setAmount("-25.00")
                .setCurrency("USD")
                .build();

        MoneyNext next = MoneyNext.parseFrom(old.toByteArray());

        assertEquals("-25.00", next.getAmount());
        assertEquals("USD", next.getCurrency());
        assertFalse(next.hasDisplaySymbol());
        assertEquals("", next.getDisplaySymbol());
    }
}
