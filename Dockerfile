# syntax=docker/dockerfile:1
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /src
COPY pom.xml .
RUN mvn -B -q dependency:go-offline
COPY src ./src
# Tests run in CI before this, so they are skipped here
RUN mvn -B -q package -DskipTests \
 && java -Djarmode=tools -jar target/hello-api.jar extract --layers --destination /extracted

# Runtime stage: JRE only, no Maven, no source code
FROM eclipse-temurin:21-jre-alpine
WORKDIR /app
# Pull in fixed OS packages that are newer than the base image (keeps the Trivy scan clean)
RUN apk upgrade --no-cache \
 && addgroup -S -g 10001 app \
 && adduser -S -u 10001 -G app -H -s /sbin/nologin app
# Spring Boot layers: least changing first, so rebuilds reuse the cache
COPY --from=build /extracted/dependencies/ ./
COPY --from=build /extracted/spring-boot-loader/ ./
COPY --from=build /extracted/snapshot-dependencies/ ./
COPY --from=build /extracted/application/ ./
# Numeric user, so Kubernetes runAsNonRoot can check it
USER 10001
EXPOSE 8080
# The JVM sizes its heap from the container memory limit, not the node memory
ENV JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75.0"
ENTRYPOINT ["java", "-jar", "/app/hello-api.jar"]
