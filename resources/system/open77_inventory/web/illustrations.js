(() => {
    const shapes = {
        pistol: ["M22 29H128L139 37V52H96L78 89H52L61 58H22Z", "M29 37H124 M66 60L57 80 M76 53H91L86 66H77"],
        longGun: ["M9 48L25 35H58L64 27H101L108 38H143V45H156V53H107L101 61H87L77 83H62L66 62H54L48 78H35L39 55H24L9 63Z", "M18 51L31 44H50 M68 38H98 M109 46H140 M68 71H78"],
        blade: ["M14 82L38 62L44 66L116 21L148 15L133 35L51 75L53 81L31 94Z", "M51 70L130 27 M25 82L38 72"],
        head: ["M40 63V53C40 27 58 18 82 18C108 18 119 36 119 58L136 65L131 75H43Z", "M82 25V58 M49 61H117 M110 68H128"],
        face: ["M34 33L57 25H103L126 33L117 67L80 85L43 67Z", "M44 37L70 45L64 58L48 53 M116 37L90 45L96 58L112 53 M72 69H88"],
        jacket: ["M55 21L72 16L80 27L88 16L105 21L131 37L144 78L124 85L111 53V94H49V53L36 85L16 78L29 37Z", "M80 29V89 M57 24L64 48L80 34L96 48L103 24 M55 66H69 M91 66H105"],
        shirt: ["M56 23L67 18Q80 36 93 18L104 23L132 39L119 59L106 52V91H54V52L41 59L28 39Z", "M68 24Q80 45 92 24 M58 84H102"],
        pants: ["M52 16H108L113 93H87L80 49L73 93H47Z", "M54 26H106 M80 26V45 M58 38L68 32 M102 38L92 32"],
        boots: ["M42 24H69V63L83 72V87H22V74L42 64Z M103 24H124V63L140 72V87H89V73L103 64Z", "M27 80H77 M94 80H135 M46 38H64 M46 49H64 M107 38H120 M107 49H120"],
        outfit: ["M61 17L80 28L99 17L124 37L137 67L119 76L108 54L104 94H87L80 68L73 94H56L52 54L41 76L23 67L36 37Z", "M80 32V60 M54 56H106 M58 43H71 M92 43H103"],
        gadget: ["M46 31L57 20H103L114 31V79L103 90H57L46 79Z", "M61 35H99V63H61Z M72 75H88"],
    };
    const clothes = {
        Head: "head", Face: "face", "Outer torso": "jacket", "Inner torso": "shirt",
        Legs: "pants", Feet: "boots", Uniforms: "outfit",
    };

    function illustrationType(category, row) {
        if (category === "clothing") return clothes[row.slot] ?? "outfit";
        if (category === "gadgets") return "gadget";
        const record = (row.record ?? "").toLowerCase();
        if (/katana|sword|blade|knife|axe|kukri|machete|tomahawk/.test(record)) return "blade";
        if (/rifle|shotgun|smg|sniper|achilles|carnage|copperhead|ajax|grad|saratoga|masamune|pozhar|defender|sidewinder|beast|tactician|crusher|kyubi|sor22|nekomata|buzzsaw/.test(record)) return "longGun";
        return "pistol";
    }

    const cache = new Map();
    window.inventoryIllustration = (category, row) => {
        const kind = illustrationType(category, row);
        if (!cache.has(kind)) {
            const canvas = document.createElement("canvas");
            canvas.width = 320;
            canvas.height = 220;
            const ctx = canvas.getContext("2d");
            if (!ctx) return null;
            ctx.scale(2, 2);
            ctx.lineJoin = "round";
            ctx.lineCap = "round";
            const [outline, details] = shapes[kind].map(path => new Path2D(path));
            const metal = ctx.createLinearGradient(0, 22, 0, 95);
            metal.addColorStop(0, "#4a7882");
            metal.addColorStop(1, "#203541");
            ctx.fillStyle = metal;
            ctx.strokeStyle = "#8ce0e2";
            ctx.lineWidth = 1.5;
            ctx.fill(outline);
            ctx.stroke(outline);
            ctx.strokeStyle = "#ff8e93";
            ctx.lineWidth = 1.25;
            ctx.stroke(details);
            cache.set(kind, canvas);
        }
        const source = cache.get(kind);
        const image = document.createElement("canvas");
        image.width = source.width;
        image.height = source.height;
        image.setAttribute("aria-hidden", "true");
        image.getContext("2d").drawImage(source, 0, 0);
        return image;
    };
})();
