import Darwin

extension BatchMoveAuthorization {
    // Executed once by Apple's system JavaScript for Automation runtime. Its source is part of
    // our binary. The request is read once and authenticated before any directory is opened.
    static let worker = #"""
    ObjC.import("Foundation");
    ObjC.bindFunction("CC_SHA256", ["void *", ["void *", "unsigned int", "void *"]]);
    ObjC.bindFunction("open", ["int", ["string", "int"]]);
    ObjC.bindFunction("openat", ["int", ["int", "string", "int"]]);
    ObjC.bindFunction("close", ["int", ["int"]]);
    ObjC.bindFunction("fchdir", ["int", ["int"]]);
    ObjC.bindFunction("fgetattrlist", ["int", ["int", "void *", "void *", "unsigned long", "unsigned long"]]);
    ObjC.bindFunction("renameatx_np", ["int", ["int", "string", "int", "string", "unsigned int"]]);
    ObjC.bindFunction("__error", ["int *", []]);
    ObjC.bindFunction("strerror", ["string", ["int"]]);

    function systemError(action) {
        const code = $.__error()[0];
        if (code === \#(EEXIST)) return Error("目标已存在，已保留两个位置的文件");
        return Error(action + " · " + $.strerror(code) + " (" + code + ")");
    }

    function decodeFields(base64) {
        return $.NSData.alloc.initWithBase64EncodedStringOptions(base64, 0);
    }

    function signature(fd, fields) {
        const bytes = $.NSMutableData.dataWithLength(\#(BatchFileAttributes.bufferSize));
        if ($.fgetattrlist(fd, fields.bytes, bytes.mutableBytes, bytes.length, 0) !== 0) throw systemError("无法核对文件身份");
        return bytes.base64EncodedStringWithOptions(0).js;
    }

    function readRequest(path, digest, count) {
        const fd = $.open(path, \#(O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC));
        if (fd < 0) throw systemError("无法打开本次请求");
        const file = $.NSFileHandle.alloc.initWithFileDescriptorCloseOnDealloc(fd, true);
        try {
            const bytes = file.readDataOfLength(count + 1);
            if (Number(bytes.length) !== count) throw Error("本次请求长度已变化");
            const hash = $.NSMutableData.dataWithLength(32);
            $.CC_SHA256(bytes.bytes, bytes.length, hash.mutableBytes);
            if (hash.base64EncodedStringWithOptions(0).js !== digest) throw Error("本次请求内容已变化");
            return JSON.parse($.NSString.alloc.initWithDataEncoding(bytes, $.NSUTF8StringEncoding).js);
        } finally {
            file.closeFile;
        }
    }

    function run(argv) {
        const path = argv[0];
        const items = readRequest(path, argv[1], Number(argv[2]));
        const directories = decodeFields("\#(BatchFileAttributes.encodedFields(BatchFileAttributes.directory))");
        const files = decodeFields("\#(BatchFileAttributes.encodedFields(BatchFileAttributes.file))");
        const fm = $.NSFileManager.defaultManager;
        const results = {};

        function openDirectory(folder) {
            const fd = $.open(folder.path, \#(O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC));
            if (fd < 0) throw systemError("无法打开父目录");
            try {
                if (signature(fd, directories) !== folder.identity) throw Error("父目录已变化");
                return fd;
            } catch (error) {
                $.close(fd);
                throw error;
            }
        }

        for (const item of items) {
            if (!fm.fileExistsAtPath(path)) break;
            let source = -1, target = -1, file = -1;
            try {
                const name = item.name;
                const targetName = item.targetName;
                for (const part of [name, targetName]) {
                    if (!part || part === "." || part === ".." || part.includes("/") || part.includes("\0")) throw Error("文件名无效");
                }
                source = openDirectory(item.source);
                target = openDirectory(item.destination);
                file = $.openat(source, name, \#(O_EVTONLY | O_NOFOLLOW_ANY | O_CLOEXEC));
                if (file < 0) throw systemError("无法打开原项目");
                if (signature(file, files) !== item.revision) throw Error("授权前后文件已变化");
                if (item.requiresEmptyDirectory) {
                    if ($.fchdir(file) !== 0) throw systemError("无法检查空目录");
                    const children = fm.contentsOfDirectoryAtPathError(".", null);
                    if (children.isNil() || Number(children.count) !== 0) throw Error("目录已非空或无法读取");
                }
                if (!fm.fileExistsAtPath(path)) break;
                if ($.renameatx_np(source, name, target, targetName, \#(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) !== 0) throw systemError("移动失败");
            } catch (error) {
                results[String(item.index)] = error.message;
            } finally {
                if (file >= 0) $.close(file);
                if (target >= 0) $.close(target);
                if (source >= 0) $.close(source);
            }
        }
        return JSON.stringify(results);
    }
    """#
}
