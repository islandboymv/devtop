import XCTest
@testable import Engine

final class MigrationsTests: XCTestCase {
    func testRecognisesMigrations() {
        XCTAssertEqual(Migrations.kind("php artisan migrate"), "artisan migrate")
        XCTAssertEqual(Migrations.kind("php artisan migrate:fresh --seed"), "artisan migrate")
        XCTAssertNil(Migrations.kind("php artisan migrate:status"))
        XCTAssertEqual(Migrations.kind("node node_modules/.bin/prisma migrate dev --name add_orders"), "prisma migrate")
        XCTAssertEqual(Migrations.kind("bin/rails db:migrate"), "rails db:migrate")
        XCTAssertEqual(Migrations.kind("python manage.py migrate"), "manage.py migrate")
        XCTAssertEqual(Migrations.kind("alembic upgrade head"), "alembic upgrade")
        XCTAssertNil(Migrations.kind("php artisan serve --port=8100"))
        XCTAssertNil(Migrations.kind("next dev -p 4000"))
    }
}
