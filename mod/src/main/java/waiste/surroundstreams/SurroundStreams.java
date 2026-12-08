package waiste.surroundstreams;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Properties;

import net.neoforged.fml.common.Mod;
import net.neoforged.fml.loading.FMLPaths;

@Mod("surroundstreams")
public final class SurroundStreams {
    public static final int DEFAULT_STREAMS = 32;
    public static final int MIN_STREAMS = 8;
    public static final int MAX_STREAMS = 128;

    public SurroundStreams() {
        wantedStreams();
    }

    /** Wunsch aus config/surroundstreams.properties (wird beim ersten Start angelegt). */
    public static int wantedStreams() {
        Path file = FMLPaths.CONFIGDIR.get().resolve("surroundstreams.properties");
        Properties props = new Properties();
        if (Files.exists(file)) {
            try (InputStream in = Files.newInputStream(file)) {
                props.load(in);
            } catch (IOException | IllegalArgumentException e) {
                System.err.println("[surroundstreams] Konnte " + file + " nicht lesen: " + e);
            }
        }
        int wanted = DEFAULT_STREAMS;
        String raw = props.getProperty("streams");
        if (raw != null) {
            try {
                wanted = Integer.parseInt(raw.trim());
            } catch (NumberFormatException e) {
                System.err.println("[surroundstreams] streams=" + raw + " ist keine Zahl, nehme " + DEFAULT_STREAMS);
            }
        } else {
            props.setProperty("streams", Integer.toString(DEFAULT_STREAMS));
            try (OutputStream out = Files.newOutputStream(file)) {
                props.store(out, "Surround Streams: gleichzeitige Audio-Streams (Vanilla 8, erlaubt "
                        + MIN_STREAMS + "-" + MAX_STREAMS + "). Wirkt nach Neustart oder F3+T.");
            } catch (IOException e) {
                System.err.println("[surroundstreams] Konnte " + file + " nicht anlegen: " + e);
            }
        }
        return Math.max(MIN_STREAMS, Math.min(MAX_STREAMS, wanted));
    }

    /**
     * Ersetzt Vanillas clamp(sqrt(gesamt), 2, 8).
     * Hoechstens die Haelfte aller OpenAL-Quellen geht an Streams, damit normale Sounds genug behalten.
     */
    public static int streamChannels(int sqrtTotal) {
        int total = sqrtTotal * sqrtTotal;
        int streams = Math.min(wantedStreams(), Math.max(8, total / 2));
        streams = Math.max(2, streams);
        System.out.println("[surroundstreams] Audio-Streams: " + streams + " (Vanilla waere "
                + Math.max(2, Math.min(sqrtTotal, 8)) + ", OpenAL-Quellen ca. " + total + ")");
        return streams;
    }
}
