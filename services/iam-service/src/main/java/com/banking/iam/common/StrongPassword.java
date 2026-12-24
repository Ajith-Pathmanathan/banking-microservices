package com.banking.iam.common;

import jakarta.validation.Constraint;
import jakarta.validation.Payload;

import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;

@Constraint(validatedBy = StrongPasswordValidator.class)
@Target(ElementType.FIELD)
@Retention(RetentionPolicy.RUNTIME)
public @interface StrongPassword {
    String message() default "must have at least 12 characters, at most 72 bytes, "
            + "and an upper-case letter, a lower-case letter, a digit and a special character";
    Class<?>[] groups() default {};
    Class<? extends Payload>[] payload() default {};}
