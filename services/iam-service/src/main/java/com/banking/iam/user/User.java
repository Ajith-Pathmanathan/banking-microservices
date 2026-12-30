package com.banking.iam.user;

import jakarta.persistence.*;
import org.hibernate.annotations.CreationTimestamp;
import org.hibernate.annotations.UpdateTimestamp;

import java.time.Instant;
import java.time.LocalDate;
import java.util.UUID;

@Entity
@Table(name = "users")
public class User {
    @Id
    @GeneratedValue(strategy = GenerationType.UUID)
    private UUID id;
    private String email;
    private boolean emailVerified;
    private String passwordHash;
    private String firstName;
    private String lastName;
    private String phoneNumber;
    private boolean phoneVerified;
    private LocalDate dateOfBirth;
    private UserStatus status;
    private KycLevel kycLevel;
    @Version
    private long version;
    @CreationTimestamp
    @Column(updatable = false)
    private Instant createdAt;
    @UpdateTimestamp
    private Instant updatedAt;

    public User(String email, String passwordHash, String firstName, String lastName, String phoneNumber, LocalDate dateOfBirth) {
        this.email = email;
        this.passwordHash = passwordHash;
        this.firstName = firstName;
        this.lastName = lastName;
        this.phoneNumber = phoneNumber;
        this.dateOfBirth = dateOfBirth;
        this.kycLevel = KycLevel.NONE;
        this.status = UserStatus.PENDING_VERIFICATION;
    }

    protected User() {

    }
    public void verifyEmail(){
        this.emailVerified = true;
        if (this.status == UserStatus.PENDING_VERIFICATION){
            this.status = UserStatus.ACTIVE;
        }
    }

    public KycLevel getKycLevel() {
        return kycLevel;
    }

    public UUID getId() {
        return id;
    }

    public String getEmail() {
        return email;
    }

    public boolean isEmailVerified() {
        return emailVerified;
    }

    public String getPasswordHash() {
        return passwordHash;
    }

    public String getFirstName() {
        return firstName;
    }

    public String getLastName() {
        return lastName;
    }

    public String getPhoneNumber() {
        return phoneNumber;
    }

    public boolean isPhoneVerified() {
        return phoneVerified;
    }

    public LocalDate getDateOfBirth() {
        return dateOfBirth;
    }

    public UserStatus getStatus() {
        return status;
    }


    public long getVersion() {
        return version;
    }

    public Instant getCreatedAt() {
        return createdAt;
    }

    public Instant getUpdatedAt() {
        return updatedAt;
    }


}
