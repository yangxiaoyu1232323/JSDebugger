# JSDebugger 仓库详解与架构说明

## 1. 项目定位

JSDebugger 是一个 **iOS 运行时调试工具**，核心能力是：

- 在应用运行中执行 JavaScript；
- 通过 JavaScriptCore + Objective-C Runtime 调用任意 Objective-C 方法；
- 借助 libffi 处理动态参数与返回值（含部分 struct、指针、可变参数）；
- 通过插件机制暴露增强函数（如 `choose`、`introspect`）；
- 通过本地文件观察实现“保存 JS 即生效”的 Playground 调试体验。

仓库由三个主要部分构成：

- `Source/`：框架核心源码；
- `JSDebuggerDemo/`：示例 App 与 demo.js；
- `JSDebugger.podspec`：CocoaPods 打包与发布配置。

---

## 2. 顶层目录结构

```text
.
├── Source/                     # JSDebugger 框架源码
│   ├── Core/
│   │   ├── JDEngine.*          # 引擎入口与 JSContext 生命周期
│   │   ├── Runtime/            # JS/OC 桥接主体
│   │   ├── FFI/                # libffi 封装与动态调用
│   │   ├── Plugin/             # 全局函数插件机制
│   │   ├── Introspect/         # Runtime introspection 能力
│   │   └── Util/               # 工具函数与转换辅助
│   ├── FileWatcher/            # 本地文件监听（Playground）
│   ├── JSDebugger.h            # 对外聚合头
│   └── JSDebugger.modulemap    # 模块映射
├── JSDebuggerDemo/             # iOS Demo 工程
│   ├── JSDebuggerDemo/*.m      # Demo 控制器、样例方法
│   └── demo.js                 # 运行时脚本示例
├── JSDebugger.podspec          # Pod 规格（依赖、公开头、vendored libffi）
└── README.md                   # 用法说明
```

---

## 3. 技术栈与关键依赖

- **Objective-C / Objective-C++**：核心实现语言；`choose` 等插件使用 `.mm`。
- **JavaScriptCore**：提供 JS 执行环境与 C API（`JSContextRef` / `JSObjectRef` / `JSValueRef`）。
- **Objective-C Runtime**：类/方法查询、IMP 获取、属性与关联对象处理。
- **libffi（vendored）**：动态准备调用栈，支持运行时按签名调用 IMP。

`podspec` 关键信息：

- iOS 最低版本：`9.0`
- 链接框架：`JavaScriptCore`
- 链接库：`libc++`
- vendored：`Source/Core/FFI/Vendor/libffi.a`
- 对外公开头：`JDEngine.h`、`JDLocalFileObserver.h`、`JSDebugger.h`

---

## 4. 核心架构总览

从能力分层看，项目可以拆成 6 层：

1. **Engine 层**：管理 JS 全局对象与脚本执行（`JDEngine`）  
2. **JS 定义层**：把 OC Class/Instance/Method/Pointer 映射为 JS 对象（`JDClass4JS` 等）  
3. **调用桥接层**：根据方法签名构建参数元信息（`JDMethodBridge`）  
4. **FFI 执行层**：用 libffi 进行动态调用（`JDCallFunction`）  
5. **类型转换层**：JSValue 与 OC 对象/基础类型/结构体互转  
6. **插件与外围层**：全局函数扩展 + 文件监听 Playground

可用如下流程图理解主链路：

```mermaid
flowchart LR
    A[JavaScript 代码] --> B[JDEngine evaluateScript]
    B --> C[JDGlobal.getProperty]
    C -->|类名| D[JDClass4JS]
    D -->|方法名| E[JDMethod4JS]
    A -->|实例对象| F[JDInstance4JS]
    F -->|方法/属性| E
    E --> G[JDMethodBridge 构建签名]
    G --> H[JDCallFunction / libffi]
    H --> I[Objective-C IMP 执行]
    I --> J[返回值转 JSValue]
```

---

## 5. 核心模块详解

## 5.1 引擎层：`JDEngine`

文件：`Source/Core/JDEngine.h/.m`

职责：

- 单例持有 `JSGlobalContextRef`；
- 创建自定义 global class（`JDGlobal`）；
- 注册插件函数；
- 初始化默认 struct 定义；
- 对脚本做语法检查并执行；
- 统一异常输出。

关键点：

- `JDGlobalGetProperty`：当 JS 访问全局变量时，尝试按类名 `NSClassFromString` 查找 OC 类。
- 找到类则包装成 `JDClass4JS` 对象返回，形成“JS 侧按类名直接访问 OC 类”的语法体验。
- `start` 中完成插件注册和默认结构体注册（如 CGRect/CGPoint/CGSize）。

---

## 5.2 JS 对象定义层（JSDefinition）

目录：`Source/Core/Runtime/JSDefinition/`

### a) `JDClass4JS`

- 代表 OC 的 Class（含类方法入口）；
- `getProperty` 时将 JS 风格函数名格式化回 OC selector；
- 若 `class_getClassMethod` 命中，返回 `JDMethod4JS` 包装。

### b) `JDInstance4JS`

- 代表 OC 的实例对象；
- `getProperty` 先查关联对象，再查实例方法，最终返回 `JDMethod4JS`；
- `setProperty` 自动拼接 setter（`setXxx:`）并调用桥接逻辑。

### c) `JDMethod4JS`

- 代表“可调用的方法句柄”（内部私有数据是 `SEL`）；
- `callAsFunction` 中判断调用目标是类还是实例；
- 通过 Runtime 取得 `Method/IMP` 与 `NSMethodSignature`；
- 构建 `JDMethodBridge` 并转交 FFI 层执行。

### d) `JDPointer4JS`

- 用于在 JS 中承载 C 指针值（例如 `int *`, `char *` 返回值）。

---

## 5.3 调用桥接层：`JDMethodBridge`

文件：`Source/Core/Runtime/JDMethodBridge.*`

作用：

- 从 `NSMethodSignature` 提取参数/返回值编码；
- 记录 selector、IMP、调用实例；
- 产出 FFI 层可消费的标准化元数据（`JDParameter`）。

其中编码解析依赖 `JDEncoding` 相关能力，结构体会额外带上结构体名称用于后续布局处理。

---

## 5.4 FFI 动态调用层：`JDFFIContext`

文件：`Source/Core/FFI/JDFFIContext.*`

这是框架最关键的执行层，核心职责：

1. 将编码（`JDEncoding`）映射到 `ffi_type`；
2. 将 JS 参数填充到 native 地址（`JDSetJSValueToAddress`）；
3. 构造 `ffi_cif` 与参数数组，调用 `ffi_call`；
4. 将 native 返回值反向构造成 JSValue（含对象、类、指针、结构体）。

特殊能力与边界：

- 支持可变参数调用：当 JS 实参超过方法签名固定参数时，按最后参数类型扩展并追加 nil terminator。
- 支持部分结构体（通过 `JDStruct` 定义表）。
- 支持指针/字符串指针包装。
- `Block` 暂未完整支持（返回 `null`）。

---

## 5.5 类型系统与转换层

主要文件：

- `Source/Core/Runtime/JDEncoding.*`
- `Source/Core/Runtime/JDJSTypeToOCType.*`
- `Source/Core/Runtime/JDOCTypeToJSType.*`
- `Source/Core/Runtime/JDStruct.*`
- `Source/Core/Util/NSDictionary+JSConvert.*`

职责：

- 解析 ObjC type encoding（如 `@`, `:`, `^{...}`, `{CGRect=...}`）；
- 维护结构体定义并计算大小；
- 在 JS 与 OC 间做对象/数值/数组/字典/结构体转换；
- 支持把 JS plain object 识别为 `CGRect/CGPoint/CGSize`。

---

## 5.6 插件机制

主要文件：

- `Source/Core/Plugin/JDFunctionPlugin.*`
- `Source/Core/Plugin/Plugin/JDChoose.mm`
- `Source/Core/Plugin/Plugin/JDIntrospect.mm`

机制说明：

- `JDFunctionPluginManager` 维护插件实例；
- 在 `JDEngine.start` 时注入到 JS global；
- 每个插件提供 `key` + `function callback`。

内置插件：

- `choose(Class)`：遍历堆对象并返回某类（含子类）实例集合；
- `introspect(obj)`：输出并返回对象属性信息。

---

## 5.7 文件监听与 Playground

文件：`Source/FileWatcher/*`

`JDLocalFileObserver` 基于 `NSFileCoordinator` + file presenter 实现本地 JS 文件监听。  
Demo 中监听文件变化后调用：

- `[[JDEngine engine] evaluateScriptAtPath:...]`

实现“编辑并保存脚本 -> App 内即时重载执行”的调试体验。

---

## 6. 运行时调用链（端到端）

以示例 `ViewController.printNSArray_(array)` 为例：

1. JS 访问 `ViewController`，触发 `JDGlobalGetProperty`，得到 `JDClass4JS`；
2. 访问 `printNSArray_`，触发 `JDClass4JS.getProperty`，映射到 selector；
3. 返回 `JDMethod4JS`，随后被 JS 当函数调用；
4. `JDMethod4JS.callAsFunction` 获取 `Method/IMP/signature`；
5. `JDMethodBridge` 提取参数与返回值编码；
6. `JDCallFunction` 将 JS 参数转 native，准备 FFI 调用；
7. `ffi_call` 执行 IMP；
8. 返回值经转换后回到 JS。

---

## 7. Demo 工程说明

目录：`JSDebuggerDemo/`

`ViewController` 演示了多种场景：

- 类方法与实例方法调用；
- 可变参数方法调用；
- 属性 set/get（getter 通过方法形式调用）；
- struct 读写（frame）；
- 指针参数与返回值；
- 关联对象读写；
- 脚本文件监听与自动执行。

`demo.js` 则覆盖上述功能点，是最直接的功能回归脚本。

---

## 8. 扩展建议（面向维护者）

1. **新增插件**：实现 `JDFunctionPlugin`，在初始化阶段注册即可。  
2. **扩充 struct 支持**：在 `JDStruct` 增加定义与转换规则。  
3. **补全 Block 支持**：需要 JS function 与 ObjC block 之间双向桥接策略。  
4. **异常与诊断增强**：可以补充 selector 分辨失败原因、参数类型不匹配提示。  
5. **安全边界**：由于可执行任意 runtime 调用，建议仅在 Debug 或受控环境启用。

---

## 9. 架构总结

JSDebugger 的本质是一个“**Runtime + JSCore + libffi**”三层叠加的动态调用系统：

- JSCore 负责执行和对象模型；
- Runtime 负责方法查找与元信息；
- libffi 负责在运行时按签名安全地拼装调用。

通过这套设计，项目实现了“无需预先声明 JSExport，也能动态调用 Objective-C”的核心目标，并且通过插件与文件监听机制扩展到实战调试工作流。
