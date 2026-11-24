package com.banking.common.v1;

import banking.common.v1.Money;
import com.google.protobuf.InvalidProtocolBufferException;
import org.junit.jupiter.api.Test;

import java.math.BigDecimal;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotEquals;

public class MoneyRoundTripTest {

    private Money valueCheckBeforeAndAfter(Money sent) throws InvalidProtocolBufferException {
        byte[] bytes = sent.toByteArray();
        return Money.parseFrom(bytes);
    }

    @Test
    public void valueCheckBeforeAndAfter() throws InvalidProtocolBufferException {
        Money money = Money.newBuilder()
                .setAmount("1234.5600")
                .setCurrency("USD")
                .build();
        Money roundTrip = valueCheckBeforeAndAfter(money);
        assertEquals(roundTrip, money);
        assertEquals("1234.5600", roundTrip.getAmount());
        assertEquals("USD", money.getCurrency());
        assertEquals(4, new BigDecimal(roundTrip.getAmount()).scale());
        assertEquals(0, new BigDecimal("1234.56").compareTo(new BigDecimal(roundTrip.getAmount())));
    }

    @Test
    public void minusValueCheckBeforeAndAfter() throws InvalidProtocolBufferException {
        Money money = Money.newBuilder()
                .setAmount("-25.00")
                .setCurrency("USD")
                .build();
        Money roundTrip = valueCheckBeforeAndAfter(money);
        assertEquals(roundTrip, money);
        assertEquals("-25.00", roundTrip.getAmount());
        assertEquals("USD", money.getCurrency());
        assertEquals(2, new BigDecimal(roundTrip.getAmount()).scale());
        assertEquals(0, new BigDecimal("-25.00").compareTo(new BigDecimal(roundTrip.getAmount())));

    }

    @Test
    public void bigDecimalValidation() {
        double value = 0.1 + 0.2;
        double total = 0.3;
        assertNotEquals(value, total);

        BigDecimal value1 = new BigDecimal("0.1").add(new BigDecimal("0.2"));
        BigDecimal value2 = new BigDecimal("0.3");
        assertEquals(0, value1.compareTo(value2));

    }
}
