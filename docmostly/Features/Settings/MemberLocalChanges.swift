import Foundation

nonisolated extension DocmostUser {
    func withRole(_ role: String) -> DocmostUser {
        copy(role: role, deactivatedAt: deactivatedAt)
    }

    func withDeactivationDate(_ deactivatedAt: Date?) -> DocmostUser {
        copy(role: role, deactivatedAt: deactivatedAt)
    }

    private func copy(role: String?, deactivatedAt: Date?) -> DocmostUser {
        DocmostUser(
            id: id,
            name: name,
            email: email,
            avatarUrl: avatarUrl,
            role: role,
            workspaceId: workspaceId,
            locale: locale,
            timezone: timezone,
            settings: settings,
            emailVerifiedAt: emailVerifiedAt,
            invitedById: invitedById,
            lastLoginAt: lastLoginAt,
            lastActiveAt: lastActiveAt,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deactivatedAt: deactivatedAt,
            deletedAt: deletedAt,
            hasGeneratedPassword: hasGeneratedPassword
        )
    }
}

nonisolated extension DocmostSpaceMember {
    func withRole(_ role: String) -> DocmostSpaceMember {
        DocmostSpaceMember(
            id: id,
            name: name,
            email: email,
            avatarUrl: avatarUrl,
            role: role,
            type: type,
            isDefault: isDefault,
            memberCount: memberCount
        )
    }
}
