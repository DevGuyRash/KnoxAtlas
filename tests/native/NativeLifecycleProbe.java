import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.vm.JavaFunction;
import zombie.Lua.LuaEventManager;
import zombie.Lua.LuaManager;
import zombie.inventory.ItemContainer;
import zombie.iso.IsoGridSquare;
import zombie.iso.IsoObject;
import zombie.iso.sprite.IsoSprite;

public final class NativeLifecycleProbe {
    private static IsoObject fixture(IsoGridSquare square) {
        var object = new IsoObject();
        object.setSquare(square);
        var sprite = new IsoSprite();
        sprite.name = "fixtures_same_crate";
        object.setSprite(sprite);
        object.setContainer(new ItemContainer("crate", square, object));
        square.getObjects().add(object);
        return object;
    }

    public static void main(String[] args) throws Exception {
        zombie.core.random.RandStandard.INSTANCE.init();
        zombie.core.random.RandLua.INSTANCE.init();
        zombie.ZomboidFileSystem.instance.init();
        LuaManager.init();
        LuaManager.thread.debugOwnerThread = Thread.currentThread();
        zombie.SoundManager.instance = new zombie.DummySoundManager();
        zombie.iso.IsoWorld.instance.currentCell = new zombie.iso.IsoCell(300, 300);
        zombie.core.skinnedmodel.population.HairStyles.init();
        zombie.core.skinnedmodel.population.BeardStyles.init();
        LuaManager.env.rawset("nativeReplacePlayer", (JavaFunction) (frame, count) -> {
            int slot = ((Double) frame.get(0)).intValue();
            int id = ((Double) frame.get(1)).intValue();
            var descriptor = new zombie.characters.SurvivorDesc();
            descriptor.setID(id);
            descriptor.getHumanVisual().setHairColor(zombie.core.ImmutableColor.black);
            descriptor.getHumanVisual().setBeardColor(zombie.core.ImmutableColor.black);
            descriptor.getHumanVisual().setSkinColor(zombie.core.ImmutableColor.white);
            descriptor.getHumanVisual().setSkinTextureName("F_White_01");
            zombie.characters.IsoPlayer player;
            try { player = new zombie.characters.IsoPlayer(zombie.iso.IsoWorld.instance.currentCell, descriptor, 100, 200, 0, false); }
            catch (RuntimeException failure) { failure.printStackTrace(); throw failure; }
            player.playerIndex = slot;
            player.setUsername("native-lifecycle-account-" + slot);
            zombie.characters.IsoPlayer.players[slot] = player;
            if (slot == 0) zombie.characters.IsoPlayer.setInstance(player);
            return frame.push(player);
        });
        LuaManager.env.rawset("nativePlayerAbsent", (JavaFunction) (frame, count) -> {
            int slot = ((Double) frame.get(0)).intValue();
            zombie.characters.IsoPlayer.players[slot] = null;
            if (slot == 0) zombie.characters.IsoPlayer.setInstance(null);
            return 0;
        });
        LuaManager.env.rawset("nativeEvent", (JavaFunction) (frame, count) -> {
            LuaEventManager.triggerEvent((String) frame.get(0), frame.get(1));
            return 0;
        });
        LuaManager.env.rawset("nativeWorldHours", (JavaFunction) (frame, count) -> {
            zombie.GameTime.getInstance().setTimeOfDay(((Double) frame.get(0)).floatValue());
            return 0;
        });
        Path moduleRoot = Path.of(args[0]).toAbsolutePath().normalize();
        Map<String, Object> modules = new HashMap<>();
        LuaManager.env.rawset("require", (JavaFunction) (frame, count) -> {
            String name = (String) frame.get(0);
            if (!modules.containsKey(name)) {
                Path source = moduleRoot.resolve(name + ".lua").normalize();
                if (!source.startsWith(moduleRoot)) throw new IllegalArgumentException("Module outside root");
                try {
                    Object value = LuaManager.thread.call(LuaCompiler.loadstring(Files.readString(source), name, LuaManager.env), new Object[0]);
                    modules.put(name, value == null ? Boolean.TRUE : value);
                } catch (java.io.IOException failure) {
                    throw new IllegalArgumentException("Cannot load module " + name, failure);
                }
            }
            return frame.push(modules.get(name));
        });
        Object[] result = LuaManager.thread.pcall(LuaCompiler.loadstring(Files.readString(Path.of(args[1])), "native-lifecycle-consumer", LuaManager.env), new Object[0]);
        System.out.println("RESULT " + Arrays.deepToString(result));
        if (result.length == 0 || !Boolean.TRUE.equals(result[0])) System.exit(1);
    }
}
