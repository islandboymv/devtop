import Foundation

/// Database migration commands, recognised from a process's command line, so a backup can be taken first.
public enum Migrations {
    private static let rules: [(String, String)] = [
        (#"artisan\s+migrate(?!:status)(\s|$|:fresh|:refresh|:reset|:rollback)"#, "artisan migrate"),
        (#"prisma\s+(migrate\s+(dev|deploy|reset)|db\s+push)"#, "prisma migrate"),
        (#"(rails|rake)\s+db:(migrate|rollback|reset|schema:load)"#, "rails db:migrate"),
        (#"manage\.py\s+migrate"#, "manage.py migrate"),
        (#"alembic\s+(upgrade|downgrade)"#, "alembic upgrade"),
        (#"(knex|sequelize(-cli)?)\s+(migrate:latest|migrate|db:migrate)"#, "migrations"),
        (#"drizzle-kit\s+(push|migrate)"#, "drizzle-kit"),
        (#"typeorm.*migration:run"#, "typeorm migrations"),
        (#"(^|/)(goose|migrate)\s+.*\b(up|down)\b"#, "migrations"),
        (#"diesel\s+migration\s+(run|redo|revert)"#, "diesel migration"),
    ]
    private static let compiled = rules.map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    /// What kind of migration a command runs, or nil when it isn't one.
    public static func kind(_ command: String) -> String? {
        let r = NSRange(command.startIndex..., in: command)
        return compiled.first { $0.0.firstMatch(in: command, range: r) != nil }?.1
    }
}
