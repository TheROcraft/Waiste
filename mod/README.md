# Surround Streams (NeoForge 1.21.1, Client)

Minecraft legt in `com.mojang.blaze3d.audio.Library#init` die Zahl der Audio-Streams fest:

```java
int streams = Mth.clamp((int) Mth.sqrt(total), 2, 8); // höchstens 8
int normal  = Mth.clamp(total - streams, 8, 255);
```

Die Mod ersetzt den ersten `clamp`-Aufruf per Mixin (`@Redirect`, `require = 0`: passt der Code nicht,
bleibt es einfach bei Vanilla). Streams = Wert aus `config/surroundstreams.properties`
(`streams`, Standard 32, 8–128), höchstens die Hälfte aller OpenAL-Quellen. Der Rest bleibt für
normale Sounds.

Fertige Datei: [`dist/`](dist/).

Selbst bauen (Java 21, Gradle 8.14):

```bash
cd mod && gradle build
```

Ergebnis: `build/libs/surroundstreams-neoforge-1.21.1-<version>.jar`.
Test im Spiel: `gradle runClient`.
