# Floracle Database Architecture & Optimization

This directory contains the database migration scripts and setup guide tailored for the **Floracle** project, specifically addressing the database architecture optimization requirements using **PostgreSQL + Supabase + pg_partman (Native Partitioning)**.

## Architectural Deliberations & Optimizations

Based on the provided ERD, tech stack choices, and user stories, the following optimizations have been made following senior SWE best practices:

### 1. Database Naming Conventions
While the UML and ERD define entities in `CamelCase` or `PascalCase` (e.g., `SensorReading`), I mapped the schema to perfectly mirror the singular `@Entity` definitions present in the Spring Boot codebase (`user`, `plant`, `sensor`, `sensor_reading`). I have also strictly mapped the Primary Keys to `id` (e.g., `id SERIAL PRIMARY KEY` instead of `user_id` or `sensor_id` as Primary Keys) because your `Sensor.java` and `SensorReading.java` JPA models map `@Id` exactly to a field named `id`. This guarantees **100% seamless integration** without requiring you to add `@Table` and `@Column` overrides across the entire backend.

### 2. Native Partitioning (pg_partman) for Time-Series Data
Your responsibility includes maintaining virtually instant query times for historical sensor data. **CRITICAL UPDATE:** Supabase has officially deprecated TimescaleDB on new projects (Postgres 17+). To guarantee your project doesn't crash on deployment, I have architected the solution using the senior industry standard for modern Postgres: **Native Declarative Partitioning managed by `pg_partman`.**
- The `sensor_reading` table is now a natively partitioned table partitioned by range on the `timestamp` column.
- **Chunk Interval Strategy:** Using `pg_partman`, we instruct Postgres to automatically generate and manage `7-day` partition tables. This keeps active indexes in memory (RAM), avoiding costly disk I/O when fetching recent data for React Native visualizations.
- **Automated Maintenance (`pg_cron`):** `pg_partman` does not automatically create future partitions on its own. I have integrated `pg_cron` into the SQL migration to run an hourly background job (`run_maintenance_proc`) that guarantees future partitions are always created ahead of time, preventing your database from crashing after 4 weeks.
- **Composite Primary Key:** As per Native Partitioning constraints, the partitioning column (`timestamp`) is included in the Primary Key (`id`, `timestamp`).

### 3. Cascading & Integrity Constraints
- Strict Foreign Keys (`ON DELETE CASCADE` and `ON DELETE SET NULL`) have been added. For example, if a `user` is deleted, all their `plant` records and subsequently the plants' data are automatically cleaned up, preventing orphan records. If a `sensor` breaks and is removed, the `sensor_id` on the `plant` is simply set to `NULL` (since a plant can still exist without a sensor).

### 4. Indexing for High-Performance Reads
The mobile app relies on React Query to fetch historical metrics to plot via Victory Native. A compound index `idx_sensor_reading_sensor_time` on `(sensor_id, timestamp DESC)` guarantees that `SELECT * FROM sensor_reading WHERE sensor_id = X ORDER BY timestamp DESC LIMIT Y` uses an Index-Only Scan, eliminating sequential scans entirely.

---

## Database Connection Requirements

To connect the Spring Boot application (which manages user accounts and APIs) to this optimized Supabase instance, ensure the following configuration is used in the environment:

```yaml
spring:
  datasource:
    url: jdbc:postgresql://db.[PROJECT_REF].supabase.co:5432/postgres
    username: postgres
    password: ${DB_PASSWORD}
  jpa:
    hibernate:
      ddl-auto: validate # CRITICAL: Change from 'update' to 'validate' to protect Native Partition structures
```
### 🚨 Critical Configuration Policy: Hibernate `ddl-auto`
The backend configuration currently utilizes `spring.jpa.hibernate.ddl-auto=update`. **This must be strictly changed to `validate` or `none` prior to deployment.** 

Hibernate's automated schema generation (`update`) lacks the context to safely manage advanced PostgreSQL features like Declarative Partitioning and `pg_cron` jobs. If left enabled, Spring Boot may erroneously attempt to alter partitioned tables on startup, potentially corrupting the partitioning constraints. Because the schema is now strictly managed via version-controlled SQL migrations (`V1__Initial_Schema.sql`), enforcing `validate` is the industry-standard safeguard against schema drift.

### Architectural Considerations
- **Authentication Strategy:** As defined in the system architecture, authentication is strictly managed via Spring Security and JWTs. Consequently, the native Supabase Auth layer (`auth.users`) is intentionally bypassed in favor of our custom `user` table to maintain full control over the authorization flow within the Spring Boot API.
- **Connection Pooling:** For production deployments, it is highly recommended to configure the backend to use the Supabase IPv4 Connection Pooler (typically port `6543`) to optimize connection usage and prevent connection exhaustion as mobile traffic scales.
