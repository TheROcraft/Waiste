package waiste.surroundstreams.mixin;

import com.mojang.blaze3d.audio.Library;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Redirect;
import waiste.surroundstreams.SurroundStreams;

/**
 * Library.init: int streams = Mth.clamp((int) Mth.sqrt(total), 2, 8);
 * Der erste clamp-Aufruf legt die Stream-Kanaele fest, der zweite die normalen Sounds (total - streams).
 * require = 0: passt etwas nicht, bleibt einfach Vanilla - kein Absturz.
 */
@Mixin(Library.class)
public abstract class LibraryMixin {
    @Redirect(
            method = "init",
            at = @At(value = "INVOKE", target = "Lnet/minecraft/util/Mth;clamp(III)I", ordinal = 0),
            require = 0)
    private int surroundstreams$streamChannels(int value, int min, int max) {
        return SurroundStreams.streamChannels(value);
    }
}
