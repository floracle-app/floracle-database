# Floracle Database Architecture & Optimization

This directory contains the database migration scripts and setup guide tailored for the **Floracle** project, specifically addressing the database architecture optimization requirements using **PostgreSQL + Supabase + pg_partman (Native Partitioning)** based on the deeply analyzed and updated 16-table ERD.

## Architectural Deliberations & Optimizations

Based on the updated ERD, tech stack choices, and user stories, the following optimizations have been made following senior SWE best practices:

### 1. Database Naming Conventions & Schema Structure
The schema has been fully expanded and updated to strictly follow the new ERD (16 tables).
- **Exact Plural Naming:** To adhere perfectly to the structural design, all tables use `snake_case` pluralization (e.g., `care_logs`, `zone_sensors`, `vessels`). **Note for the Backend Team:** Because Spring Boot defaults to singular table names, Katie will need to explicitly map the Java `@Entity` classes using `@Table(name = "vessels")`, etc.
- **UUID Primary Keys:** The architecture has been migrated completely from sequential `BIGSERIAL` IDs to universally unique `UUID`s. The database handles this natively using `DEFAULT gen_random_uuid()`, ensuring secure, collision-free distributed ID generation.

### 2. Native Partitioning (pg_partman) for Time-Series Data
Your responsibility includes maintaining virtually instant query times for historical sensor data. **CRITICAL UPDATE:** Supabase has officially deprecated TimescaleDB on new projects (Postgres 17+). To guarantee your project doesn't crash on deployment, I have architected the solution using the senior industry standard for modern Postgres: **Native Declarative Partitioning managed by `pg_partman`.**
- The high-frequency time-series data is now split across three fully partitioned tables: `zone_readings`, `vessel_readings`, and `climate_readings`. All three are natively partitioned by range on their `recorded_at` columns.
- **Chunk Interval Strategy:** Using `pg_partman`, we instruct Postgres to automatically generate and manage `1-month` partition tables. This keeps active indexes in memory (RAM), avoiding costly disk I/O when fetching recent data for React Native visualizations.
- **Automated Maintenance (`pg_cron`):** `pg_partman` does not automatically create future partitions on its own. I have integrated `pg_cron` into the SQL migration to run an hourly background job (`run_maintenance_proc`) that guarantees future partitions are always created ahead of time, preventing your database from crashing.
- **Composite Primary Key:** As per Native Partitioning constraints, the partitioning column (`recorded_at`) is included in the Primary Key (`id`, `recorded_at`).

### 3. Cascading & Integrity Constraints
- Strict Foreign Keys (`ON DELETE CASCADE`, `ON DELETE SET NULL`, and `ON DELETE RESTRICT`) have been added. For example, if a `vessel` is deleted, all its `care_logs` and `vessel_readings` are automatically cleaned up. Lookups for static configurations like `care_action_types` are strictly restricted from deletion if they are in use.

### 4. Indexing for High-Performance Reads
The mobile app relies on fetching historical metrics to plot via charts. Compound indexes `idx_zone_readings_zone_time` on `(zone_id, recorded_at DESC)`, `idx_vessel_readings_vessel_time` on `(vessel_id, recorded_at DESC)`, and `idx_climate_readings_climate_time` on `(climate_id, recorded_at DESC)` guarantee that queries fetching the latest readings use an Index-Only Scan, eliminating sequential scans entirely. Additionally, Foreign Key indexes (e.g., `idx_plants_vessel_id`, `idx_care_logs_plant_id`) were explicitly added to prevent table scans on high-traffic relation lookups.

### 5. Zip Code Geocoding Reference (Free API Alternative)
To prevent reliance on paid geolocation APIs (e.g. Google Maps) for weather forecasting, a local `zip_codes` reference table has been integrated.
- **Data Sourcing:** The team should download the free, open-source SimpleMaps US Zip Codes CSV (`https://simplemaps.com/data/us-zips`).
- **Data Ingestion:** Instead of writing a complex migration script, developers can effortlessly load this dataset directly into Supabase via the Supabase Dashboard UI using the "Import data from CSV" feature on the newly created `zip_codes` table.
- **Backend Flow:** The Spring Boot API (`ZipCodeService`) directly queries this table to instantly map user-inputted Zip Codes to the precise Lat/Long coordinates required for the Open-Meteo climate API.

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
- **Authentication Strategy:** As defined in the system architecture, authentication is strictly managed via Spring Security and JWTs. Consequently, the native Supabase Auth layer (`auth.users`) is intentionally bypassed in favor of our custom `users` table to maintain full control over the authorization flow within the Spring Boot API.
- **Connection Pooling:** For production deployments, it is highly recommended to configure the backend to use the Supabase IPv4 Connection Pooler (typically port `6543`) to optimize connection usage and prevent connection exhaustion as mobile traffic scales.
