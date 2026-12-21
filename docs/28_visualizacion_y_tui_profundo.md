# Visualización y TUI a Profundidad: Teoría, Gráficos en Terminal, Código y Arquitectura

Este documento explica **de principio a fin y a bajo nivel** cómo C++ dibuja gráficos complejos en una terminal de texto dentro de este proyecto, cómo se modela la visualización genérica de cada contenedor en [`containers/visual/visualization.h`](../containers/visual/visualization.h) y cómo nace, se dibuja, responde al teclado y se actualiza la interfaz interactiva (TUI) en [`containers/visual/Tui.h`](../containers/visual/Tui.h) y [`containers/visual/Tui.cpp`](../containers/visual/Tui.cpp).

> **Nota sobre otros documentos:** [`docs/01_visualizacion.md`](01_visualizacion.md) y [`docs/15_visualizacion_y_tui.md`](15_visualizacion_y_tui.md) documentan versiones anteriores del motor (cuando solo existían árboles binarios y sin soporte para `BTree`, `BPlusTree`, `RTree` ni el renderizador Braille de `Graph`). Este documento refleja la **arquitectura completa actual** del repositorio.

---

## Índice

1. [Teoría de bajo nivel: ¿cómo dibuja C++ en una terminal?](#1-teoría-de-bajo-nivel-cómo-dibuja-c-en-una-terminal)
   - 1.1 La terminal como flujo de bytes y grilla de celdas
   - 1.2 Secuencias de escape ANSI / VT100 (CSI y SGR)
   - 1.3 El problema UTF-8: bytes vs. columnas visuales
   - 1.4 Syscalls POSIX: `isatty`, `ioctl`, `termios`, `read` y `SIGWINCH`
   - 1.5 Por qué existe un framebuffer en memoria (`Canvas` / `Screen`)
2. [Arquitectura del motor de visualización (`visualization.h`)](#2-arquitectura-del-motor-de-visualización-visualizationh)
   - 2.1 Diseño desacoplado con Concepts de C++20/23
   - 2.2 El mixin `VisualOp` y concurrencia (`traversalops.h`)
   - 2.3 Adaptadores por contenedor: cómo se grafica cada estructura
   - 2.4 `Painter` y la paleta de 256 colores
   - 2.5 `Canvas`: el lienzo elástico y el truco de las continuaciones vacías
   - 2.6 Algoritmo de layout de árboles (`Box` y `layout()`): Reingold–Tilford n-ario
   - 2.7 Pintado en capas (`paint_box()`): cajas 3×W y tabla de uniones
   - 2.8 Las tres disposiciones de `print_tree`: `Vertical`, `Sideways` y `Cursor`
   - 2.9 Secuencias (`print_chain`, `print_cells`) y tablas (`print_table`)
3. [Cómo nace la TUI (`Tui.h` / `Tui.cpp`)](#3-cómo-nace-la-tui-tuih--tuicpp)
   - 3.1 Arranque, verificación TTY y RAII con `TerminalGuard`
   - 3.2 El framebuffer `Screen`, `glyphs()`, clipping 2D y `flush()` optimizado
   - 3.3 Anatomía de la pantalla: cómo nace cada sección en `App::draw()`
   - 3.4 Los 16 contenedores en la TUI y sus renderizadores dedicados
   - 3.5 Gráficos vectoriales en terminal: el mapa Braille + Bresenham de `GraphTab`
4. [Entrada de teclado: de bytes crudos a acciones](#4-entrada-de-teclado-de-bytes-crudos-a-acciones)
   - 4.1 `read_key()`: decodificación de flechas y timeout `VTIME`
   - 4.2 Borrado UTF-8 seguro en `Backspace`
   - 4.3 Máquina de estados `App::on_key()` y prioridad de teclas
5. [El ciclo de actualización: Immediate-Mode TUI y `SIGWINCH`](#5-el-ciclo-de-actualización-immediate-mode-tui-y-sigwinch)
   - 5.1 Anatomía de un frame completo
   - 5.2 Redimensionamiento instantáneo sin polling (`SIGWINCH` sin `SA_RESTART`)
6. [Comparativa `Canvas` vs. `Screen` y guía para extender el sistema](#6-comparativa-canvas-vs-screen-y-guía-para-extender-el-sistema)
7. [Referencia rápida de secuencias ANSI utilizadas](#7-referencia-rápida-de-secuencias-ansi-utilizadas)

---

## 1. Teoría de bajo nivel: ¿cómo dibuja C++ en una terminal?

### 1.1 La terminal como flujo de bytes y grilla de celdas

A diferencia de una ventana gráfica (OpenGL, Vulkan, SDL), un programa de consola en C++ **no tiene acceso a píxeles**. Su única salida es un descriptor de archivo (`STDOUT_FILENO = 1`, envuelto por `std::cout`) al que escribe un **flujo secuencial de bytes**.

Al otro lado de ese descriptor está un **emulador de terminal** (como Kitty, Alacritty, GNOME Terminal, WezTerm, Konsole o el terminal integrado de un IDE) conectado mediante un pseudoterminal (PTY). Internamente, el emulador mantiene:

1. Una **grilla 2D de celdas** de `W` columnas × `H` filas (por ejemplo, `120 × 35`). Cada celda guarda un glifo Unicode y atributos visuales (color de texto, color de fondo, negrita, inverso).
2. Un **cursor** `(cx, cy)` que indica en qué celda se escribirá el próximo carácter recibido.
3. Un **estado gráfico actual** (color y estilo activo) que se aplica a cada carácter que llega.
4. **Dos buffers de pantalla**:
   - **Buffer principal**: donde queda el historial con scroll del shell.
   - **Buffer alternativo**: una pantalla limpia del tamaño exacto de la ventana, sin scrollback, usada por aplicaciones a pantalla completa (`vim`, `htop`, `less` y nuestra TUI).

```
Programa C++ (std::cout)
   │  flujo de bytes: "\033[H\033[1;38;5;86m┏━━━┓\033[0m..."
   ▼
Kernel Linux (PTY master/slave)
   │
   ▼
Emulador de terminal (parser VT100/ANSI)
   ├── Si ve ESC '[' ... → ejecuta comando (mover cursor, cambiar color, cambiar buffer)
   └── Si ve bytes UTF-8 → dibuja glifo en grid[cy][cx] con el estilo activo y avanza cx++
```

### 1.2 Secuencias de escape ANSI / VT100 (CSI y SGR)

Las órdenes a la terminal se envían incrustadas en el mismo flujo de texto empezando por el byte `ESC` (`0x1B`, `\033` en octal, `27` en decimal) seguido de `[`. Esto se llama **CSI** (*Control Sequence Introducer*).

Existen dos familias clave en el proyecto:

1. **SGR (*Select Graphic Rendition*) — terminan en `m`**: cambian el color o estilo.
   - `\033[0m`: resetea todos los estilos.
   - `\033[1m`: negrita.
   - `\033[2m`: tenue (*dim*).
   - `\033[7m`: video inverso (intercambia fondo y texto; útil para cursores y selecciones, incluso en terminales monocromas).
   - `\033[38;5;Nm`: color de texto `N` de la **paleta de 256 colores** (`0..255`).
   - `\033[48;5;Nm`: color de fondo `N` de la paleta de 256 colores.
   - Combinables con `;`: por ejemplo `"1;38;5;231;48;5;62"` significa negrita + texto blanco (`231`) + fondo violeta/índigo (`62`).

2. **Control de cursor y pantalla**:
   - `\033[H`: mueve el cursor a la esquina superior izquierda `(1, 1)`.
   - `\033[s` / `\033[u`: guarda / restaura la posición del cursor.
   - `\033[nA` / `\033[nB` / `\033[nC`: mueve el cursor `n` filas arriba / abajo / columnas a la derecha.
   - `\033[?1049h` / `\033[?1049l`: activa / desactiva el **buffer de pantalla alternativo**.
   - `\033[?25l` / `\033[?25h`: oculta / muestra el cursor parpadeante del sistema.

### 1.3 El problema UTF-8: bytes vs. columnas visuales

En ASCII puro, `1 byte == 1 carácter == 1 columna`. Pero nuestra interfaz y nuestros diagramas usan caracteres Unicode de dibujo de cajas, flechas y Braille:

| Carácter | Nombre | Bytes en UTF-8 | `std::string::size()` | Columnas en pantalla |
|---|---|---|---:|---:|
| `A` | ASCII | `41` | 1 | 1 |
| `─` | Box horizontal | `E2 94 80` | 3 | 1 |
| `╭` | Esquina redondeada | `E2 95 AD` | 3 | 1 |
| `→` | Flecha derecha | `E2 86 92` | 3 | 1 |
| `●` | Círculo sólido | `E2 97 8F` | 3 | 1 |
| `⣿` | Braille 8 puntos | `E2 A3 BF` | 3 | 1 |
| `á` | Letra acentuada | `C3 A1` | 2 | 1 |

Si un motor de dibujo usara `char` por celda o midiera anchos con `.size()`, **todo quedaría desalineado** y cortar un string por índice de byte partiría caracteres UTF-8 por la mitad (produciendo ``).

El proyecto resuelve esto en dos niveles:
- Cada celda de `Canvas` y `Screen` guarda un `std::string` (no un `char`), capaz de alojar los 1–4 bytes de un punto de código UTF-8.
- En `Tui.cpp`, la función `glyphs()` decodifica UTF-8 inspeccionando el primer byte de cada secuencia para saber cuántos bytes ocupa cada carácter y cuántas columnas reales mide una cadena (`width_of()`).

### 1.4 Syscalls POSIX: `isatty`, `ioctl`, `termios`, `read` y `SIGWINCH`

Para pasar de un programa "de texto por líneas" a una TUI real sin librerías externas (`ncurses`, `FTXUI`), `visualization.h` y `Tui.cpp` hablan directamente con el kernel de Linux mediante 5 llamadas POSIX:

| Syscall / API | Header | Para qué la usa el proyecto |
|---|---|---|
| `isatty(fd)` | `<unistd.h>` | Saber si `stdin`/`stdout`/`stderr` están conectados a una terminal real (TTY) o redirigidos a archivo/pipe. |
| `ioctl(fd, TIOCGWINSZ, &ws)` | `<sys/ioctl.h>` | Consultar al kernel las dimensiones actuales de la ventana (`ws.ws_col`, `ws.ws_row`). |
| `tcgetattr` / `tcsetattr` | `<termios.h>` | Cambiar la terminal de **modo canónico** (espera Enter y hace eco) a **modo raw** (entrega cada byte al instante sin eco). |
| `read(STDIN_FILENO, &c, 1)` | `<unistd.h>` | Leer bytes crudos del teclado sin pasar por el buffering de `std::cin`. |
| `sigaction(SIGWINCH, ...)` | `<csignal>` | Capturar el cambio de tamaño de ventana para interrumpir `read()` y redibujar al instante. |

### 1.5 Por qué existe un framebuffer en memoria (`Canvas` / `Screen`)

En una terminal no puedes dibujar "un nodo aquí, luego una línea hacia arriba y luego volver atrás" directamente sobre `std::cout` sin provocar parpadeo (*flickering*) ni depender de conocer de antemano el ancho total de todos los subárboles.

Por eso tanto `visualization.h` como `Tui.cpp` implementan el patrón clásico de gráficos por computadora: **componer en un framebuffer en memoria y volcar al final**.

```mermaid
flowchart LR
    C["Contenedor<br/>(AVL, BTree, Graph, Sheet...)"] --> L["Cálculo geométrico<br/>(layout / proyección)"]
    L --> FB["Framebuffer en memoria<br/>Canvas (elástico) o Screen (W×H)"]
    FB --> S["Serialización a string<br/>(bytes UTF-8 + códigos ANSI)"]
    S --> OUT["std::ostream / std::cout<br/>(volcado atómico)"]
```

---

## 2. Arquitectura del motor de visualización (`visualization.h`)

Todo el motor reside en [`containers/visual/visualization.h`](../containers/visual/visualization.h) (600 líneas), dentro de `namespace visual` (API pública) y `namespace visual::detail` (implementación interna).

### 2.1 Diseño desacoplado con Concepts de C++20/23

**Regla de oro:** `visualization.h` **no incluye ningún header de contenedor** (`avl.h`, `BTree.h`, `Graph.h`, etc.). En su lugar, define contratos estructurales mediante `concept` de C++20 (`visualization.h:27-99`):

```mermaid
flowchart BT
    BTV["BinaryTreeView<br/>child(h, bool)"] --> TVB["TreeViewBase<br/>Handle, root(), valid(), label()"]
    MTV["MultiwayTreeView<br/>children(h) → input_range"] --> TVB
    TV["TreeView<br/>Binary || Multiway"] --> BTV
    TV --> MTV
    HTV["HasTreeView<br/>c.tree_view() → TreeView"] --> TV

    LV["LinkedView<br/>Node::m_pNext"] --> LIN["LinearView<br/>begin(), end(), os << *begin()"]
    DLV["DoubleLinkedView<br/>Node::m_pPrev"] --> LV
    CV["CircularView<br/>C::is_circular"] --> LV

    HTAB["HasTableView<br/>c.table_view() → TableView"] --> TAB["TableView<br/>rows(), cols(), col_header(), cell_text()"]
    PV["PrintableView<br/>c.print(os)"]
```

Veamos la separación clave para árboles (`visualization.h:27-55`):

```cpp
template <class V>
concept TreeViewBase = requires(const V& v, typename V::Handle h, std::ostream& os) {
    { v.root() } -> std::same_as<typename V::Handle>;
    { v.valid(h) } -> std::convertible_to<Bool>;
    v.label(os, h);
};

template <class V>
concept BinaryTreeView = TreeViewBase<V> && requires(const V& v, typename V::Handle h) {
    { v.child(h, true) } -> std::same_as<typename V::Handle>;
};

template <class V>
concept MultiwayTreeView = TreeViewBase<V> && requires(const V& v, typename V::Handle h) {
    { v.children(h) } -> std::ranges::input_range;
    requires std::convertible_to<std::ranges::range_value_t<decltype(v.children(h))>, typename V::Handle>;
};

template <class V>
concept TreeView = BinaryTreeView<V> || MultiwayTreeView<V>;
```

**¿Por qué `Handle` es un tipo asociado y no `Node*`?**
Porque cada estructura identifica sus nodos de forma distinta:
- Un árbol binario (`BinaryTree`, `AVL`, `Merkle`, `ExprTree`) usa `const Node*`.
- Un `Heap` vive en un arreglo contiguo y sus nodos son índices `size_t`.
- Un `BTree`, `BPlusTree` o `RTree` usa `const Page*`.

Con `detail::children(v, h)` (`visualization.h:176-183`), ambos tipos de árbol convergen en una única interfaz uniforme en tiempo de compilación (`if constexpr`):

```cpp
template <TreeView V> std::vector<typename V::Handle> children(const V& v, typename V::Handle h) {
    if constexpr (MultiwayTreeView<V>) {
        auto&& kids = v.children(h);
        return {std::ranges::begin(kids), std::ranges::end(kids)};
    } else {
        return {v.child(h, false), v.child(h, true)};
    }
}
```

Nótese un detalle sutil pero vital: **se conservan los hijos no válidos** en el vector devuelto (en un árbol binario siempre devuelve 2 elementos `{izq, der}`, aunque alguno sea `nullptr`). Esto permite al algoritmo de layout saber si un único hijo es izquierdo o derecho, o en qué posición relativa estaba un hijo de un árbol n-ario.

### 2.2 El mixin `VisualOp` y concurrencia (`traversalops.h`)

Los algoritmos de `visual::` son funciones libres. Para convertirlos en métodos ergonómicos (`arbol.print_tree(std::cout)`, `lista.visualize(std::cout)`) sin herencia virtual ni CRTP verboso, [`containers/core/traversalops.h:156-196`](../containers/core/traversalops.h#L156-L196) usa **C++23 Deducing `this`** (`this const Self& self`):

```cpp
class VisualOp {
public:
    template <class Self>
        requires visual::HasTreeView<Self>
    void print_tree(this const Self& self, std::ostream& os,
                    visual::Layout layout = visual::Layout::Vertical) {
        auto lock = LockedTraversal::guard(self);
        visual::print_tree(os, self.tree_view(), layout);
    }

    template <class Self>
        requires visual::LinearView<Self>
    void print_linear(this const Self& self, std::ostream& os) {
        auto lock = LockedTraversal::guard(self);
        visual::print_linear(os, self);
    }

    template <class Self>
        requires visual::HasTableView<Self>
    void print_table(this const Self& self, std::ostream& os) {
        visual::print_table(os, self.table_view());
    }

    template <class Self>
        requires visual::HasTreeView<Self> || visual::HasTableView<Self> ||
                 visual::LinearView<Self> || visual::PrintableView<Self>
    void visualize(this const Self& self, std::ostream& os) {
        if constexpr (visual::HasTreeView<Self>)       self.print_tree(os);
        else if constexpr (visual::HasTableView<Self>) self.print_table(os);
        else if constexpr (visual::LinearView<Self>)   self.print_linear(os);
        else                                           self.print(os);
    }
};
```

Dos detalles de ingeniería notables:
1. **Concurrencia (`LockableOp`)**: `print_tree` y `print_linear` toman el `std::recursive_mutex` del contenedor antes de recorrerlo, evitando lecturas inconsistentes si otro hilo muta la estructura. En cambio, `print_table` **no** toma el mutex externamente porque `Sheet::table_view()` construye un *snapshot* autocontenido bajo su propio `lock_guard` (`spreadsheet.h:344-363`).
2. **Prioridad de `visualize()`**: `HasTreeView` > `HasTableView` > `LinearView` > `PrintableView`. Por eso un `Heap` (que cumple `HasTreeView` y `LinearView`) se dibuja como árbol por defecto en `visualize()`, pero también puede dibujarse como arreglo con `print_linear()`.

### 2.3 Adaptadores por contenedor: cómo se grafica cada estructura

Esta tabla resume cómo se conecta **cada contenedor del proyecto** con el motor de visualización:

| Contenedor | Archivo | Concept(s) que cumple | `Handle` / Mecanismo | Etiqueta generada |
|---|---|---|---|---|
| `Vector` | `lists/vector.h` | `LinearView` | Iterador secuencial | `operator<<` de `GeneralNode`: `(valor,ref)` |
| `LinkedList` (simple, doble, circular, doble circular) | `lists/linkedlist.h` | `LinearView`, `LinkedView`, (+ `DoubleLinkedView`, `CircularView`) | Detectado por `Node::m_pNext`, `Node::m_pPrev`, `is_circular` | Cajas con `(valor,ref)` y flechas `->` o `<->` |
| `Heap` (`MinHeap`, `MaxHeap`) | `trees/Heap.h:88-103` | `HasTreeView` (`BinaryTreeView`) + `LinearView` | `size_t` (`child(i,s) = 2*i + 1 + s`) | `(*data)[i]` → `(valor,ref)` |
| `BinaryTree` | `trees/binarytree.h:111-128` | `HasTreeView` (`BinaryTreeView`) + `LinearView` | `const Node*` (`m_pChild[side]`) | Virtual `print_node`: `(valor,ref)` |
| `AVLTree` | `trees/avl.h:136-138` | Hereda `BinaryTreeBase::View` | `const Node*` | Sobrescribe `print_node`: `(valor,ref)[balance]` |
| `MerkleTree` | `trees/merkletree.h` | Hereda `BinaryTreeBase::View` | `const Node*` | `(hash, índice_hoja)` (`-1` si es interno) |
| `ExprTree` | `spreadsheet/exprtree.h:326` | Hereda `BinaryTreeBase::View` | `const Node*` | Sobrescribe `print_node`: solo el token (`+`, `A1`, `SUMA`) |
| `BTree` | `trees/BTree.h:262-288` | `HasTreeView` (`MultiwayTreeView`) | `ConstPagePtr`, `children(page)` de `0..size()` | Claves separadas por `\|` (ej. `20\|50`) |
| `BPlusTree` | `trees/BPlusTree.h:672-698` | `HasTreeView` (`MultiwayTreeView`) + `LinearView` | `const Page*`, `children(page)` vacío en hojas | Claves separadas por `\|` |
| `RTree` | `trees/RTree.h:604-633` | `HasTreeView` (`MultiwayTreeView`) | `const Page*`, `entry(i).child.get()` | `[minx miny maxx maxy]` (+ ids separados por `,` en hojas) |
| `HashTable` | `hashing/hashtable.h:192` | Delega `print_tree` a su `AVLTree` interno | `const Node*` del AVL interno | `(clave,valor)[balance]` |
| `Sheet` | `spreadsheet/spreadsheet.h:319-373` | `HasTableView` (`TableView`) | Snapshot disperso ordenado por `(row, col)` + `std::lower_bound` | Valores evaluados con cabeceras `A, B, ...` |
| `Graph` | `graphs/Graph.h:386-394` | `PrintableView` | Lista de adyacencia `print(os)` | `A -> B(2) C(2.5)` (y mapa Braille en la TUI) |

### 2.4 `Painter` y la paleta de 256 colores

`Painter` (`visualization.h:122-148`) encapsula el coloreado ANSI y garantiza que **nunca se filtren códigos de escape** a archivos o buffers que no sean una terminal:

```cpp
static Bool enabled(const std::ostream& os) {
    if (color_mode != ColorMode::Auto) return color_mode == ColorMode::Always;
    if (std::getenv("NO_COLOR")) return false;
    return (&os == &std::cout && isatty(fileno(stdout))) ||
           (&os == &std::cerr && isatty(fileno(stderr)));
}
```

- Respeta el estándar de facto [`NO_COLOR`](https://no-color.org/).
- Si ejecutas `./main avl > salida.txt`, `isatty(fileno(stdout))` devuelve `0` y el archivo queda en texto plano limpio.
- Los estilos viven en `visual::style` (`visualization.h:111-119`) como `constexpr std::string_view`:
  - `edge = "38;5;103"` (gris azulado para aristas y bordes)
  - `levels[6] = {"1;38;5;220", "1;38;5;87", "1;38;5;120", "1;38;5;177", "1;38;5;111", "1;38;5;210"}` — cada nivel de profundidad `depth` recibe `levels[depth % 6]`, facilitando seguir la jerarquía visualmente.

### 2.5 `Canvas`: el lienzo elástico y el truco de las continuaciones vacías

`visual::detail::Canvas` (`visualization.h:232-315`) es una matriz irregular `std::vector<std::vector<Cell>> m_rows` que crece bajo demanda mediante `row_at(y, width)`:

```cpp
struct Cell {
    std::string text = " ";   // " " = vacía; "" = continuación ocupada; otro = glifo/etiqueta
    std::string_view style;   // código ANSI (sin "\033[" ni "m")
    Bool blank() const { return text == " "; }
};
```

Cuando se escribe una etiqueta multi-carácter con `label(x, y, text, style)`:

```cpp
void label(std::ptrdiff_t x, std::ptrdiff_t y, std::string_view text, std::string_view style) {
    auto& row = row_at(y, x + static_cast<std::ptrdiff_t>(text.size()));
    row[x] = {std::string(text), style};
    for (std::size_t i = 1; i < text.size(); ++i)
        row[x + i] = {"", style};
}
```

```
label(2, 1, "20|50", "1;38;5;220"):

  x:     0     1       2       3    4    5    6
       ┌───┬───┬─────────┬────┬────┬────┬────┐
  y=1  │ ␠ │ ␠ │ "20|50" │ "" │ "" │ "" │ "" │
       └───┴───┴─────────┴────┴────┴────┴────┘
                   ▲       └──────┬───────┘
          emite 1 solo SGR    ocupan columnas pero imprimen 0 bytes
                              y NO son blank() ("" != " ")
```

**Ventajas de este diseño:**
1. Una etiqueta se envuelve en **un solo** par `\033[...m ... \033[0m` en vez de repetir códigos ANSI en cada letra.
2. El índice de columna `x` en `m_rows[y]` sigue coincidiendo 1-a-1 con la columna visual de pantalla.
3. Al imprimir (`print_row`), se recorta el espacio en blanco sobrante al final de cada línea usando `std::find_if(row.rbegin(), row.rend(), ...)` para no desperdiciar bytes ni provocar saltos de línea fantasmas en terminales estrechas.

### 2.6 Algoritmo de layout de árboles (`Box` y `layout()`): Reingold–Tilford n-ario

El corazón geométrico de `visualization.h` está en `Box` y `layout()` (`visualization.h:318-371`). Su objetivo es resolver un problema clásico de dibujo de grafos:

> Colocar todos los nodos de un árbol (binario o n-ario) de modo que:
> 1. Ningún par de cajas se solape en ningún nivel.
> 2. Los subárboles hermanos queden **lo más compactos posible** (mínimo 1 columna libre entre sus contornos).
> 3. Cada padre quede centrado sobre sus hijos.

Cada nodo medido se representa con un `Box`:

```cpp
struct Box {
    std::string text;
    std::ptrdiff_t dx = 0, x = 0;
    std::vector<std::pair<std::ptrdiff_t, std::ptrdiff_t>> contour;
    std::vector<Box> kids;
    std::ptrdiff_t box_width() const { return static_cast<std::ptrdiff_t>(text.size()) + 4; }
    std::ptrdiff_t center() const { return x + box_width() / 2; }
};
```

- `box_width()` es `text.size() + 4` porque la caja lleva `"│ "` a la izquierda y `" │"` a la derecha.
- `contour[d] = {min_col, max_col}` almacena el rango horizontal ocupado por todo este subárbol a profundidad relativa `d` (donde `d = 0` es la propia caja del nodo).

`layout(v, h)` trabaja en **recursión post-orden** (de las hojas hacia la raíz) en 4 fases:

#### Fase 1: Medir hijos válidos
Recorre `kids = children(v, h)` y construye recursivamente `box.kids` solo para los hijos donde `v.valid(kids[i])` es verdadero, guardando en `only` el índice posicional del último hijo válido.

#### Fase 2: Empaquetar hermanos de izquierda a derecha mediante contornos
Mantiene un contorno acumulado `below` de todos los hermanos colocados hasta el momento. Para cada nuevo hermano `k`:

```cpp
if (!below.empty()) {
    auto shift = std::numeric_limits<std::ptrdiff_t>::min();
    for (std::size_t i = 0; i < std::min(below.size(), k.contour.size()); ++i)
        shift = std::max(shift, below[i].second + 2 - k.contour[i].first);
    k.dx = shift;
}
```

**¿Por qué `+ 2`?**
Porque `contour[i]` son índices **inclusivos** `[min, max]`. Si el hermano izquierdo termina en la columna `5`, el derecho debe empezar al menos en `5 + 2 = 7`, dejando la columna `6` completamente libre (1 espacio de separación).

```
Nivel 0:  below = [0 .. 5]       k.contour = [0 .. 4]   → necesita shift >= 5 + 2 - 0 = 7
Nivel 1:  below = [-2 .. 9]      k.contour = [-1 .. 3]  → necesita shift >= 9 + 2 - (-1) = 12
Nivel 2:  below = [1 .. 4]       (k no tiene nivel 2)   → no restringe

shift = max(7, 12) = 12  →  k.dx = 12
```

Luego fusiona el contorno desplazado de `k` dentro de `below`:
`below[i] = { min(below[i].first, k.contour[i].first + k.dx), max(below[i].second, k.contour[i].second + k.dx) }`.

#### Fase 3: Posicionar el padre (`center`)
Hay tres casos (`visualization.h:358-365`):
1. **Hoja (`0` hijos):** `center = width / 2`, luego `box.x = 0`.
2. **Múltiples hijos (`>= 2`):** se centra exactamente entre el centro del primer hijo y el del último (ya desplazados):
   $$\text{center} = \left\lfloor \frac{(\text{front.center} + \text{front.dx}) + (\text{back.center} + \text{back.dx})}{2} \right\rfloor$$
3. **Un único hijo (`1` hijo):** calcula de qué lado estaba ese hijo respecto al centro de los slots originales:
   $$\text{side} = 2 \cdot \text{only} - (\text{kids.size()} - 1)$$
   - En un árbol binario (`kids.size() == 2`): si `only == 0` (hijo izquierdo), `side = -1 < 0`, así que `center = child.center + 2` (padre desplazado a la derecha). Si `only == 1` (hijo derecho), `side = +1 > 0`, así que `center = child.center - 2` (padre desplazado a la izquierda).
   - En un árbol n-ario con un hijo exactamente central (`side == 0`), el padre queda justo encima (`+0`).

#### Fase 4: Construir el contorno propio y normalizar coordenadas en `draw()`
```cpp
box.x = center - width / 2;
box.contour.push_back({box.x, box.x + width - 1});
box.contour.insert(box.contour.end(), below.begin(), below.end());
```
Como las coordenadas locales pueden volverse negativas (por ejemplo, cuando un padre es más ancho que su hijo izquierdo o un subárbol crece hacia la izquierda), `detail::draw(v)` busca la mínima columna de todo el contorno (`left`) y llama a `paint_box(canvas, box, -left, 0)` para trasladar todo el árbol de manera que su borde más izquierdo caiga exactamente en `x = 0`.

### 2.7 Pintado en capas (`paint_box()`): cajas 3×W y tabla de uniones

`paint_box(canvas, b, ox, depth)` (`visualization.h:374-414`) recorre el `Box` en **pre-orden** acumulando el desplazamiento global `ox += b.dx`. Cada nivel ocupa **4 filas** (`y = 4 * depth`):

- Fila `y + 0`: borde superior `┌─────┐` (color del nivel `depth`)
- Fila `y + 1`: contenido `│ txt │` (color del nivel `depth`)
- Fila `y + 2`: borde inferior `└─────┘` (y `┬` en el centro `c` si tiene hijos)
- Fila `y + 3`: **bus horizontal de conectores** en color `style::edge`
- Fila `y + 4`: borde superior de los hijos, donde se sobrescribe `┴` sobre cada `tops[i]` en el color del nivel `depth + 1`.

```
y+0:         ┌────────┐
y+1:         │ 20|50  │
y+2:         └───┬────┘
y+3:      ┌──────┼──────┐       ← bus horizontal (lo..hi) con c justo encima de un hijo
y+4:   ┌──┴──┐┌──┴──┐┌──┴──┐
y+5:   │ 10  ││ 30  ││ 70  │
y+6:   └─────┘└─────┘└─────┘
```

La elección del glifo central `joint` en `(c, y + 3)` cubre **todos los casos posibles** (binarios y n-arios, con o sin un hijo alineado verticalmente con `c`, indicado por `Bool down`):

| Condición horizontal | `down == true` (hay hijo en `x == c`) | `down == false` (no hay hijo en `x == c`) |
|---|---|---|
| `lo < c && hi > c` (hijos a ambos lados) | `┼` | `┴` |
| `lo < c` (solo a la izquierda) | `┤` | `┘` |
| `hi > c` (solo a la derecha) | `├` | `└` |
| `lo == c && hi == c` (único hijo justo debajo) | `│` | `│` |

Y para el resto de los hijos `x != c` sobre el bus `y + 3`:
- Si `x == lo` → `┌`
- Si `x == hi` → `┐`
- Si está en medio (`lo < x < hi`) → `┬`

Este enfoque **por capas** (primero `hline(lo, hi, y+3, "─")`, luego esquinas y derivaciones, finalmente `joint` en `c`) es trivial gracias a que `Canvas` es una matriz sobrescribible.

### 2.8 Las tres disposiciones de `print_tree`: `Vertical`, `Sideways` y `Cursor`

`visual::print_tree(os, v, layout)` (`visualization.h:534-541`) despacha a tres modos:

1. **`Layout::Vertical`** (`print_vertical`, líneas 515-519):
   - Compone el `Canvas` con `draw(v)`.
   - Llama a `fits(os, canvas)`, que consulta `ioctl(fd, TIOCGWINSZ, &ws)` para obtener `ws.ws_col`.
   - **Plan B automático:** si `canvas.width() > ws.ws_col`, cambia automáticamente a `print_sideways(os, v)` para evitar que la terminal parta las líneas y destruya el diagrama.
   - Si no es una terminal (`cols == 0`, por ejemplo al redirigir a un archivo), `fits()` devuelve `true` y siempre imprime el árbol vertical completo.

2. **`Layout::Sideways`** (`sideways`, líneas 202-229):
   - No usa `Canvas`; imprime directamente al stream, con la raíz a la izquierda y el árbol creciendo hacia la derecha.
   - **Generalización a n-arios:** divide los hijos válidos en dos mitades usando `upper_half(i, n) = (2 * i >= n)`. La mitad derecha se imprime **arriba** (`┌────` para el superior, `├────` para intermedios) y la izquierda **abajo** (`├────` para intermedios, `└────` para el inferior).
   - Recibe tres prefijos acumulados (`above`, `line`, `below`) que propagan `"│     "` solo cuando la rama necesita continuar verticalmente hacia un hermano.
   - En la raíz (`balance = true`), cuenta los nodos de `upper` y `lower` con `count()` y rellena con líneas verticales `│` para que la raíz quede centrada verticalmente entre ambas mitades.

3. **`Layout::Cursor`** (`print_cursor`, líneas 522-529):
   - Pensado para animaciones o salidas en sitio sin borrar el contexto circundante.
   - Reserva `rows = canvas.height()` líneas con `\n`, retrocede hacia arriba (`\033[rowsA`) y guarda el ancla (`\033[s`).
   - `Canvas::print_at_cursor` salta en cada fila al ancla (`\033[u`), baja `y` filas (`\033[yB`), salta `first_ink(row)` columnas a la derecha (`\033[xC`) **sin sobrescribir los espacios a la izquierda**, y escribe desde la primera tinta hasta la última.
   - Al final sitúa el cursor debajo del árbol (`\033[u\033[rowsB\r`).

### 2.9 Secuencias (`print_chain`, `print_cells`) y tablas (`print_table`)

- **`print_linear(os, c)`** (`visualization.h:544-549`): decide en compilación con `if constexpr (LinkedView<C>)`:
  - **`print_chain`** (líneas 440-477): construye 3 líneas paralelas (`top`, `mid`, `bot`) dibujando cada nodo dentro de una caja `┌─┐ / │ val │ / └─┘`, unidas por `" -> "` o `" <-> "` (si `DoubleLinkedView<C>`), empezando en `head` y terminando en `null` o `(vuelve a head)` (si `CircularView<C>`).
  - **`print_cells`** (líneas 480-507): construye 4 líneas paralelas (`top`, `middle`, `bottom`, `index`) formando celdas contiguas `┌───┬───┐` con el índice centrado debajo de cada celda.
- **`print_table(os, v)`** (`visualization.h:552-596`):
  - Valida con `check_table_bounds(cols, rows)` que `cols * rows <= 100'000` (protegiéndose contra overflow en la multiplicación mediante división `cols > max_table_cells / rows`), lanzando `std::length_error` si se supera.
  - Calcula un ancho uniforme de columna (`max(10, encabezados, celdas)`) y alinea con `std::setw`.

---

## 3. Cómo nace la TUI (`Tui.h` / `Tui.cpp`)

[`containers/visual/Tui.h`](../containers/visual/Tui.h) expone únicamente `void RunTUI();`. Todo el motor de la interfaz está encapsulado en un `namespace` anónimo dentro de [`containers/visual/Tui.cpp`](../containers/visual/Tui.cpp) (1607 líneas). Se lanza desde [`main.cpp:16-19`](../main.cpp#L16-L19) ejecutando `./main tui`.

### 3.1 Arranque, verificación TTY y RAII con `TerminalGuard`

```cpp
void RunTUI() {
    if (!isatty(STDIN_FILENO) || !isatty(STDOUT_FILENO)) {
        std::cerr << "La TUI requiere una terminal interactiva (TTY).\n";
        return;
    }
    TerminalGuard guard;
    App().run();
}
```

Si ambos descriptores son terminales interactivas, nace `TerminalGuard` (`Tui.cpp:176-200`), una clase **RAII** (*Resource Acquisition Is Initialization*) que transforma la terminal en su constructor y **garantiza restaurarla** en su destructor (incluso si ocurre una excepción no capturada):

```cpp
TerminalGuard() {
    tcgetattr(STDIN_FILENO, &m_orig);
    termios raw = m_orig;
    raw.c_lflag &= ~static_cast<tcflag_t>(ICANON | ECHO | ISIG);
    raw.c_cc[VMIN] = 1;
    raw.c_cc[VTIME] = 0;
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);

    struct sigaction sa {};
    sa.sa_handler = on_winch; // sin SA_RESTART: read() se interrumpe al redimensionar
    sigemptyset(&sa.sa_mask);
    sigaction(SIGWINCH, &sa, nullptr);

    std::cout << "\033[?1049h\033[?25l" << std::flush;
}
```

**¿Qué hace exactamente cada flag de `termios`?**
- `~ICANON`: desactiva el modo canónico (line-buffered). Ya no espera a que pulses `Enter`; cada pulsación llega inmediatamente a `read()`.
- `~ECHO`: evita que la terminal imprima automáticamente las teclas que pulsas (la TUI decide qué y dónde dibujar).
- `~ISIG`: evita que `Ctrl+C` (`0x03`) mate el proceso abruptamente con `SIGINT` sin pasar por `~TerminalGuard()`. En su lugar, el byte `3` llega a `on_key()`, que activa `m_quit = true` y sale limpiamente restaurando la terminal.
- `VMIN = 1, VTIME = 0`: `read()` bloquea indefinidamente hasta recibir al menos 1 byte (0% uso de CPU mientras el usuario no pulsa nada).
- `\033[?1049h\033[?25l`: entra en la pantalla alternativa y oculta el cursor.

Al destruirse `guard`, ejecuta `\033[0m\033[?25h\033[?1049l` y `tcsetattr(STDIN_FILENO, TCSAFLUSH, &m_orig)`, devolviendo al usuario su shell intacto.

### 3.2 El framebuffer `Screen`, `glyphs()`, clipping 2D y `flush()` optimizado

#### Decodificación UTF-8 (`glyphs` y `width_of`, `Tui.cpp:57-69`)

```cpp
std::vector<std::string_view> glyphs(std::string_view s) {
    std::vector<std::string_view> out;
    for (std::size_t i = 0; i < s.size();) {
        auto c = static_cast<Byte>(s[i]);
        std::size_t n = c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4;
        n = std::min(n, s.size() - i);
        out.push_back(s.substr(i, n));
        i += n;
    }
    return out;
}
```

Según el estándar UTF-8, los bits más significativos del primer byte determinan la longitud de la secuencia:
- `0xxxxxxx` (`< 0x80`) → 1 byte (ASCII)
- `110xxxxx` (`< 0xE0`) → 2 bytes (latino acentuado, etc.)
- `1110xxxx` (`< 0xF0`) → 3 bytes (cajas, flechas, Braille, `…`)
- `11110xxx` (`>= 0xF0`) → 4 bytes (emojis, símbolos suplementarios)

Cada elemento devuelto es un `std::string_view` sin copias que apunta al slice exacto de `s`.

#### El framebuffer `Screen` (`Tui.cpp:72-162`)

A diferencia de `Canvas` (que es un vector de vectores de ancho variable), `Screen` asigna **un solo bloque contiguo** de `m_w * m_h` celdas (`m_cells[y * m_w + x]`), inicializadas a `" "` con estilo vacío.

Sus primitivas de dibujo son:
- `put(x, y, g, style)`: escribe un glifo con chequeo de bordes `[0, m_w) × [0, m_h)`.
- `text(x, y, s, style, max_w)`: dibuja hasta `max_w` glifos; si `s` no cabe, reemplaza el último glifo visible por `"…"` y devuelve las columnas consumidas.
- `fill(r, style)`: rellena un `Rect{x, y, w, h}` con espacios y un estilo (usado para resaltar filas seleccionadas, celdas de `Spreadsheet` y limpiar el fondo de los modales).
- `hline(x, y, w, g, style)`: línea horizontal.
- `panel(r, title, focused, hue)`: dibuja un marco alrededor de `r`. Si `focused == true` usa bordes gruesos `┏━┓┃┗┛` (`k_heavy`); si no, redondeados `╭─╮│╰╯` (`k_round`). Así el foco es distinguible incluso sin color.
- `footer(r, s, style)`: escribe una leyenda alineada a la derecha sobre el borde inferior del panel.

#### Clipping 2D (`put_clipped`, `Tui.cpp:165-171`)

Cuando un árbol, arreglo o tabla es más grande que su panel y el usuario hace scroll (`m_sx`, `m_sy`), las coordenadas pueden caer fuera del rectángulo interior `clip`. `put_clipped` descarta cualquier glifo fuera de `[clip.x, clip.x + clip.w) × [clip.y, clip.y + clip.h)` **sin invadir el marco ni otros paneles**.

#### Volcado atómico y compresión de estados ANSI (`Screen::flush`, `Tui.cpp:133-153`)

```cpp
void flush(std::ostream& os) const {
    static const Bool no_color = std::getenv("NO_COLOR") != nullptr;
    std::string out = "\033[H";
    std::string_view cur = "\x01";
    for (Int y = 0; y < m_h; ++y) {
        for (Int x = 0; x < m_w; ++x) {
            const auto& c = m_cells[static_cast<std::size_t>(y * m_w + x)];
            auto st = c.style;
            if (no_color) st = (st == color::sel || st == color::cursor) ? std::string_view("7") : color::none;
            if (st != cur) {
                out += "\033[0m";
                if (!st.empty()) out.append("\033[").append(st).append("m");
                cur = st;
            }
            out += c.g;
        }
        if (y + 1 < m_h) out += "\r\n";
    }
    out += "\033[0m";
    os << out << std::flush;
}
```

Tres optimizaciones cruciales:
1. **Un solo `write` al final**: todo el frame se concatena en un único `std::string out` y se envía de golpe. La terminal recibe la pantalla completa de una sola vez → **cero parpadeo**.
2. **No borra la pantalla con `\033[2J`**: simplemente lleva el cursor a `(1, 1)` con `\033[H` y sobrescribe cada una de las `w × h` celdas. Borrar antes de pintar causaría un destello negro entre frames.
3. **Run-length encoding de estilos**: solo emite `\033[0m\033[...m` cuando `st != cur`. Si 40 celdas seguidas tienen el mismo color, se envía el código ANSI **una sola vez**. En modo `NO_COLOR`, conserva video inverso (`"7"`) únicamente para la selección y el cursor de entrada.

### 3.3 Anatomía de la pantalla: cómo nace cada sección en `App::draw()`

Cuando `App` se construye (`Tui.cpp:1277-1317`), organiza los **16 contenedores** en **4 grupos** (`std::vector<Group> m_groups`), cada uno con pestañas polimórficas que heredan de `ContainerTab` (`std::unique_ptr<ContainerTab>`):

| Grupo | Tecla | Contenedores incluidos |
|---|---|---|
| `[1] Listas` | `1` | `Vector`, `LinkedList`, `CircularList`, `DoubleList`, `CircularDouble` |
| `[2] Árboles` | `2` | `MinHeap`, `MaxHeap`, `BinaryTree`, `AVL`, `BTree`, `BPlusTree`, `RTree`, `MerkleTree` |
| `[3] Tablas` | `3` | `HashTable`, `Spreadsheet` |
| `[4] Grafos` | `4` | `Graph` |

En cada frame, `App::draw(Screen& s)` (`Tui.cpp:1374-1384`) reparte el área `(w, h)` de forma responsiva:

```
┌─ w (ej. 120 columnas) ──────────────────────────────────────────────────────────┐
│◄─── side_w = clamp(w*3/10, 28, 40) ───►◄─────────── w - side_w ────────────────►│
│┏━ [1] Listas ━━━━━━━━━━━━━━━┓╭─ BinaryTree · 7 nodos ──────────────────────────╮│
│┃ ▶ Vector           4 elem  ┃│ Árbol binario de búsqueda: izq < nodo < der.    ││
│┃   LinkedList      4 nodos  ┃│ Cada nodo se muestra como (valor, ref).         ││
│┃   ...                      ┃│                                                 ││
│┗━━━━━━━━━━━━━━━━━━ 1 de 5 ━━┛│                ┌────────┐                       ││
│╭─ [2] Árboles ──────────────╮│                │ (50,1) │                       ││
││   MinHeap                  ││           ┌────┴────┬───┴────┐                  ││
││   ...                      ││      ┌────┴───┐          ┌───┴────┐             ││
│╰────────────────── 1 de 8 ──╯│      │ (30,2) │          │ (70,3) │             ││
│╭─ [3] Tablas ───────────────╮│      └────────┘          └────────┘             ││
││ ...                        ││                                                 ││
│╰────────────────────────────╯╰──────────────────────── Enter: entrar al panel ─╯│
│╭─ [4] Grafos ───────────────╮╭─ Registro ──────────────────────────────────────╮│
││ ...                        ││ ✓ BinaryTree › insert(42)                       ││ body_h - log_h
│╰────────────────────────────╯│ ✓ AVL › remove(30)                              ││  + log_h
│╭─ Acciones ─────────────────╮│                                                 ││ (log_h = 7 si
││ a  Insertar                │╰─────────────────────────────────────────────────╯│  body_h>=28, si no 5)
││ d  Eliminar                │                                                   │
│╰────────────────────────────╯                                                   │
├─────────────────────────────────────────────────────────────────────────────────┤
│ elegir container: ↑↓ | cambiar grupo: ←→ | entrar al panel: Enter | ayuda: ?    │ ← fila h-1 (keybar)
└─────────────────────────────────────────────────────────────────────────────────┘
```

Cómo se construye cada sección:

1. **Panel Lateral (`draw_sidebar`, líneas 1386-1425)**:
   - Calcula la altura total necesaria `need` para mostrar los 4 grupos expandidos más el panel `Acciones`.
   - **Auto-colapso inteligente**: si `need > r.h` (ventana baja), activa `collapse = true`. Los grupos inactivos se encogen a `h = 3` filas mostrando solo su pestaña seleccionada, mientras el grupo activo permanece expandido.
   - Cada grupo tiene un color distintivo de `color::hue(gi * 3 + 1)` y un pie `"sel+1 de total"`.
   - En cada fila muestra `▶ ` si es la pestaña activa, su nombre y, alineado a la derecha, `tab->summary()` si queda espacio (`room > 4`).
   - El espacio restante debajo lo ocupa el subpanel `Acciones` con la lista `tab().actions()`.

2. **Panel Principal (`draw_main`, líneas 1427-1439)**:
   - Título: `t.name() + " · " + t.summary()`.
   - Pie contextual: `" Esc: volver a la lista "` si `m_main_focus`, o `" Enter: entrar al panel "` si el foco está en la barra lateral.
   - Margen interior `in{r.x + 2, r.y + 1, r.w - 4, r.h - 2}`: imprime `t.about()` en la línea 0, `t.legend()` en la línea 1 (si no está vacía) y cede el rectángulo restante a `t.render(s, ...)`.

3. **Panel Registro (`draw_log`, líneas 1441-1451)**:
   - Historial circular en `std::deque<Msg> m_log` (máximo 200 entradas, prefijadas con `tab().name() + " › "`).
   - Calcula `start = max(0, m_log.size() - (r.h - 2))` para mostrar siempre las últimas operaciones con `✓` (verde) o `✗` (rojo).

4. **Barra de Teclas (`draw_keybar`, líneas 1453-1471)**:
   - Ocupa la última fila `s.h() - 1`. Adapta sus atajos dinámicamente según `m_mode` (`Input`, `Help`, `Normal`) y `m_main_focus` (incluso distingue si la pestaña tiene `enter_action()`, como `Spreadsheet`, para mostrar `"mover celda"` en lugar de `"desplazar"`).

5. **Modales flotantes (`draw_input` y `draw_help`, líneas 1473-1520)**:
   - Se dibujan **al final** de `App::draw()`, aplicando el **algoritmo del pintor** (lo que se dibuja después tapa lo anterior).
   - Primero llaman a `s.fill(r)` para limpiar el rectángulo centrado, luego `s.panel(r, ..., true)` con borde grueso.
   - En `draw_input`, si el texto `m_input` excede el ancho interior `room = r.w - 7`, hace scroll horizontal mostrando los últimos `room` glifos UTF-8 y coloca una celda `" "` con `color::cursor` (`"7"`, video inverso) al final.

### 3.4 Los 16 contenedores en la TUI y sus renderizadores dedicados

Todas las pestañas implementan la interfaz polimórfica `ContainerTab` (`Tui.cpp:408-439`):

```cpp
class ContainerTab {
public:
    virtual std::string summary() const = 0;           // resumen en sidebar y título
    virtual std::vector<Action> actions() const = 0;   // teclas de operación
    virtual Msg run(Char key, const std::string& in) = 0;
    virtual void render(Screen& s, Rect area) const = 0;

    virtual Bool navigate(const KeyEvent&) { return false; } // navegación propia (Spreadsheet)
    virtual Char enter_action() const { return 0; }          // qué hace Enter dentro del panel
    virtual std::string initial_input(Char) const { return ""; } // precarga en modal Input
    void scroll(Int dx, Int dy);                             // actualiza m_sx, m_sy >= 0
};
```

#### El puente entre `visualization.h` y `Tui.cpp`: `draw_tree()` (`Tui.cpp:296-306`)

```cpp
template <visual::TreeView V> void draw_tree(Screen& s, Rect a, const V& view, Int sx, Int sy) {
    if (!view.valid(view.root())) return empty_hint(s, a);
    auto canvas = visual::detail::draw(view);
    const auto& rows = canvas.rows();
    for (Int r = 0; r < a.h && sy + r < static_cast<Int>(rows.size()); ++r) {
        const auto& row = rows[static_cast<std::size_t>(sy + r)];
        for (std::size_t x = 0; x < row.size(); ++x)
            if (!row[x].text.empty() && !row[x].blank())
                put_clipped(s, a, a.x + static_cast<Int>(x) - sx, a.y + r, row[x].text, row[x].style);
    }
}
```

La TUI **no duplica** el algoritmo de layout de árboles: llama directamente a `visual::detail::draw(view)` para obtener el `Canvas` completo y proyecta cada celda no vacía sobre `Screen`, desplazada por `(-sx, -sy)` y recortada por `put_clipped(s, a, ...)`. Esto permite hacer pan/scroll libre en árboles arbitrariamente grandes (`MinHeap`, `MaxHeap`, `BinaryTree`, `AVL`, `BTree`, `BPlusTree`, `RTree`, `MerkleTree` y el AST de `Spreadsheet`).

#### Renderizadores específicos por pestaña

| Clase Tab | Cómo dibuja su área `a` | Detalles clave |
|---|---|---|
| `VectorTab` | `draw_array(s, a, m_vec, m_sy)` | Calcula ancho común `cw` y cuántos caben por fila `per_row = max(1, (a.w - 1)/(cw + 1))`. Hace *wrapping* automático en bloques de 5 filas (caja de 3 + índice + 1 línea libre) coloreando cada elemento con `color::hue(idx)`. |
| `LinkedListTab<ListType>` | `draw_chain(s, a, m_list, m_sy)` | Usa `visual::DoubleLinkedView<C>` (`" ⇄ "` vs `" → "`) y `visual::CircularView<C>` (`" ↺ vuelve al inicio"` vs `" → ∅"`). Dibuja cajas de 3 líneas con *wrapping* automático si la siguiente caja o conector excede `a.x + a.w`. |
| `HeapTab<HeapType>` | `draw_tree(s, a, m_heap.tree_view(), m_sx, m_sy)` | Reutiliza el `Heap::View` basado en índices. |
| `SearchTreeTab<TreeType>` | `draw_tree(s, a, m_tree.tree_view(), m_sx, m_sy)` | Sirve tanto para árboles binarios (`BinarySearchTree`, `AVLSearchTree`) como para `BTreeOf<Int>` (`MultiwayTreeView`) sin cambiar una línea. |
| `BPlusTreeTab` | Cabecera de hojas + `draw_tree` | En `a.y` recorre el iterador de hojas enlazadas (`m_tree.begin()..end()`) mostrando `Hojas (k): 10 → 20 → ...`, y desde `a.y + 2` dibuja el árbol B+. Soporta búsqueda por rango (`r`). |
| `RTreeTab` | Cabecera MBR/entradas + `draw_tree` | Muestra `MBR: [...]` global, `altura`, la lista `id:[box]` en `a.y + 1`, y el árbol R desde `a.y + 3`. Soporta consulta por ventana (`s`) y vecino más cercano (`n`). |
| `MerkleTab` | Hash raíz + bloques + `draw_tree` | Muestra `Raíz: <hash>` en `a.y`, `[0] tx1  [1] tx2 ...` en `a.y + 1` y el árbol desde `a.y + 3`. |
| `HashTableTab` | Tabla `Clave │ Valor` | Calcula el ancho máximo de clave `kw`, dibuja encabezado con separador `───┼───` y recorre `m_table` en orden con scroll vertical `m_sy`. |
| `SpreadsheetTab` | Barra de fórmula + grilla virtual + AST en vivo | **1)** En `a.y` muestra `B2 = 110  fórmula: =A1+A2*B1`. **2)** Si `m_show_ast && a.h >= 14`, divide el panel verticalmente por la mitad. **3)** La grilla tiene cámara móvil `(r0, c0)` que sigue al cursor `(m_row, m_col)`; colorea errores `#...` en rojo, números en verde y texto en naranja. **4)** En la mitad inferior llama a `m_sheet.formula(cur)` y dibuja su `ExprTree` con `draw_tree` en tiempo real. |
| `GraphTab` | Mapa Braille 2D + tabla de adyacencia | Descrito en detalle en la sección 3.5. |

### 3.5 Gráficos vectoriales en terminal: el mapa Braille + Bresenham de `GraphTab`

`GraphTab::draw_map()` (`Tui.cpp:873-950`) es la pieza gráficamente más avanzada del proyecto: rasteriza aristas diagonales en un plano cartesiano 2D con **8× la resolución de una celda de texto**.

#### 1. Subpíxeles Unicode Braille (`2 × 4` puntos por celda)

El bloque Unicode Braille (`U+2800` a `U+28FF`) contiene exactamente $2^8 = 256$ caracteres: todas las combinaciones posibles de una matriz de **2 columnas × 4 filas** de puntos.

```
Columna:    0      1
Fila 0:  0x01   0x08     (bits 0 y 3)
Fila 1:  0x02   0x10     (bits 1 y 4)
Fila 2:  0x04   0x20     (bits 2 y 5)
Fila 3:  0x40   0x80     (bits 6 y 7)
```

En `Tui.cpp:890-899`:
- Para un rectángulo de `m.w × m.h` celdas de terminal, el lienzo subpíxel mide `sw = m.w * 2` de ancho por `sh = m.h * 4` de alto.
- `dots` es un arreglo de `m.w * m.h` bytes (un byte por celda). Encender el subpíxel `(x, y)` es una operación bit a bit $O(1)$:
  ```cpp
  dots[(y / 4) * m.w + (x / 2)] |= bit[y % 4][x % 2];
  ```
- Un arreglo paralelo `hot` marca qué celdas pertenecen al camino mínimo calculado por `A*` (`on_path`) para pintarlas en `color::accent` (dorado) en vez de `color::frame`.

#### 2. Proyección del mundo `(x, y)` al lienzo subpíxel

Calcula la caja delimitadora `[minx, maxx] × [miny, maxy]` de todos los vértices y aplica un escalado uniforme (`scale = min(usable_w / dx, usable_h / dy)`) para **no distorsionar la geometría**, centrando el grafo con `(offx, offy)`:
- `px(x) = round(offx + (x - minx) * scale)`
- `py(y) = round(offy + (maxy - y) * scale)` ← invierte el eje Y porque en pantalla `y` crece hacia abajo.

#### 3. Rasterización de aristas con el Algoritmo de Bresenham (`Tui.cpp:912-920`)

Para cada arista entre `(x0, y0)` y `(x1, y1)` (evitando duplicar aristas no dirigidas con `if (!directed && nb < v.key) return;`), traza la línea entera sin flotantes mediante Bresenham clásico:

```cpp
Int ex = std::abs(x1 - x0), ey = -std::abs(y1 - y0);
Int sx = x0 < x1 ? 1 : -1,  sy = y0 < y1 ? 1 : -1;
for (Int x = x0, y = y0, err = ex + ey;;) {
    plot(x, y, path);
    if (x == x1 && y == y1) break;
    Int e2 = 2 * err;
    if (e2 >= ey) err += ey, x += sx;
    if (e2 <= ex) err += ex, y += sy;
}
```

#### 4. Pesos y flechas direccionales en 8 octantes (`Tui.cpp:921-929`)

- La etiqueta del peso se coloca en el punto medio de la arista en coordenadas de celda: `((x0 + x1) / 4, (y0 + y1) / 8)`.
- Si la arista es **dirigida** (`!m_graph.has_edge(nb, v.key)`), calcula su ángulo en radianes con `atan2(y0 - y1, x1 - x0)`, lo cuantiza a uno de los 8 octantes (`0..7`) para elegir entre `{"→", "↗", "↑", "↖", "←", "↙", "↓", "↘"}`, y coloca la flecha al **75% del recorrido** (`(x0 + 3*x1)/8, (y0 + 3*y1)/16`) apuntando hacia el destino.

#### 5. Codificación manual UTF-8 de Braille y composición en 3 capas (`Tui.cpp:932-949`)

Para cada celda donde `dots[i] != 0`, el punto de código Unicode es `cp = 0x2800 + dots[i]` (rango `U+0800..U+FFFF`, siempre 3 bytes en UTF-8):

```cpp
Int cp = 0x2800 + dots[i];
const Char g[] = {
    static_cast<Char>(0xE2),                        // 1110_0010 (0x2800 >> 12 == 2)
    static_cast<Char>(0x80 | (cp >> 6 & 0x3F)),     // 10_xxxxxx
    static_cast<Char>(0x80 | (cp & 0x3F))           // 10_xxxxxx
};
s.put(m.x + cx, m.y + cy, std::string_view(g, 3), hot[i] ? color::accent : color::frame);
```

Finalmente se dibujan las 3 capas en orden de Z-order:
1. **Capa 1 (fondo):** glifos Braille de todas las aristas.
2. **Capa 2 (media):** pesos y flechas direccionales (`labels`).
3. **Capa 3 (frente):** vértices (`●` + nombre), siempre legibles encima de las líneas y resaltados si forman parte del último `BFS`, `DFS` o `A*`.

Debajo del mapa, `draw_table()` (`Tui.cpp:953-991`) dibuja la tabla de adyacencia con columnas `Vértice`, `Pos` y `│ Vecinos (peso)`, scrolleable en ambos ejes (`m_sx`, `m_sy`).

---

## 4. Entrada de teclado: de bytes crudos a acciones

### 4.1 `read_key()`: decodificación de flechas y timeout `VTIME`

En modo raw, una letra normal como `'a'` llega como 1 byte (`0x61`), pero una tecla especial como **Flecha Arriba** llega como una secuencia de **3 bytes**: `27 ('\033')`, `'['`, `'A'` (o `27, 'O', 'A'` en modo aplicación).

Esto crea una ambigüedad clásica en terminales Unix: **cuando llega el byte `27`, ¿el usuario pulsó `Esc` o acaba de empezar una flecha?**

`read_key()` (`Tui.cpp:212-238`) lo resuelve cambiando temporalmente los parámetros de `termios`:

```cpp
if (c == 27) {
    termios cur{};
    tcgetattr(STDIN_FILENO, &cur);
    termios nonblock = cur;
    nonblock.c_cc[VMIN] = 0;
    nonblock.c_cc[VTIME] = 1; // espera hasta 1 décima de segundo (100 ms)
    tcsetattr(STDIN_FILENO, TCSANOW, &nonblock);
    Byte seq[2]{};
    ssize_t n1 = read(STDIN_FILENO, &seq[0], 1);
    ssize_t n2 = n1 > 0 ? read(STDIN_FILENO, &seq[1], 1) : 0;
    tcsetattr(STDIN_FILENO, TCSANOW, &cur);
    if (n2 > 0 && (seq[0] == '[' || seq[0] == 'O')) {
        if (seq[1] == 'A') return {K::Up, 0};
        if (seq[1] == 'B') return {K::Down, 0};
        if (seq[1] == 'C') return {K::Right, 0};
        if (seq[1] == 'D') return {K::Left, 0};
    }
    return {K::Esc, 0};
}
```

- Si fue una flecha, la terminal envía los 3 bytes en microsegundos → `n1 == 1` y `n2 == 1` al instante, devolviendo `K::Up/Down/Left/Right`.
- Si el usuario pulsó `Esc` solo, pasan 100 ms sin llegar otro byte → `n1 == 0`, restaura `cur` y devuelve `K::Esc`.

### 4.2 Borrado UTF-8 seguro en `Backspace`

Cuando el usuario borra en `Mode::Input` (`Tui.cpp:1537-1540`), no basta con hacer `m_input.pop_back()` una vez: si el último carácter era `'á'` (`C3 A1`), quitar un solo byte dejaría un byte huérfano `C3` inválido.

```cpp
while (!m_input.empty() && (static_cast<Byte>(m_input.back()) & 0xC0) == 0x80)
    m_input.pop_back();
if (!m_input.empty()) m_input.pop_back();
```

En UTF-8, **todos los bytes de continuación** tienen el patrón binario `10xxxxxx` (`(b & 0xC0) == 0x80`). El bucle descarta todos los bytes de continuación y el `pop_back()` final elimina el byte líder del carácter.

### 4.3 Máquina de estados `App::on_key()` y prioridad de teclas

El estado interactivo de `App` se gobierna por dos variables: `Mode m_mode` (`Normal`, `Input`, `Help`) y `Bool m_main_focus` (`false` = barra lateral, `true` = panel principal).

```mermaid
stateDiagram-v2
    [*] --> Normal_Sidebar

    state Normal {
        Normal_Sidebar --> Normal_Main : Enter / 0 / Tab
        Normal_Main --> Normal_Sidebar : Esc / Tab / 1..4
    }

    Normal_Sidebar --> Help : "?"
    Normal_Main --> Help : "?"
    Help --> Normal : Esc / Enter / "?" / q

    Normal_Sidebar --> Input : Tecla de acción con prompt
    Normal_Main --> Input : Tecla de acción con prompt / Enter en Spreadsheet
    Input --> Normal : Enter (ejecuta) / Esc (cancela)
```

Orden exacto de despacho en `on_key(ev)` (`Tui.cpp:1531-1595`):

1. **Si `m_mode == Mode::Input`**: captura todo el teclado (`Esc` cancela, `Enter` vuelve a `Normal` y llama `execute(m_pending, m_input)`, `Backspace` borra 1 glifo UTF-8, cualquier byte `>= 32` se añade a `m_input`).
2. **Si `m_mode == Mode::Help`**: `Esc`, `Enter`, `?` o `q` cierran el modal.
3. **Atajos globales en `Mode::Normal`** (funcionan sin importar dónde esté el foco):
   - `q` o `Ctrl+C` (`ch == 3`): `m_quit = true`.
   - `?`: abre `Mode::Help`.
   - `0`: salta el foco al panel principal (`m_main_focus = true`).
   - `1..4`: cambia al grupo `ch - '1'` y devuelve el foco a la barra lateral.
   - **Acciones del contenedor activo**: recorre `tab().actions()`; si `a.key == ev.ch`, llama a `start_action(a)` (si `a.prompt.empty()` ejecuta al instante; si no, abre `Mode::Input` precargado con `tab().initial_input(a.key)`).
   - `Tab`: alterna `m_main_focus`.
4. **Si `m_main_focus == true`**:
   - `Esc`: regresa el foco a la barra lateral.
   - `Enter`: si la pestaña define `enter_action()` (en `SpreadsheetTab` es `'e'`), dispara esa acción.
   - Delegación a `tab().navigate(ev)`: `SpreadsheetTab` intercepta flechas/`hjkl` para mover `(m_row, m_col)` y devuelve `true`.
   - Si `navigate()` devuelve `false`, flechas/`hjkl` hacen pan sobre el lienzo: `scroll(±4, 0)` en horizontal y `scroll(0, ±2)` en vertical.
5. **Si `m_main_focus == false` (barra lateral)**:
   - `↑/↓` o `k/j`: `move_selection(±1)` dentro del grupo actual.
   - `←/→` o `h/l`: rota de grupo cíclicamente (`(m_group ± 1) % m_groups.size()`).
   - `Enter`: entra al panel principal (`m_main_focus = true`).

---

## 5. El ciclo de actualización: Immediate-Mode TUI y `SIGWINCH`

### 5.1 Anatomía de un frame completo

La TUI usa arquitectura **Immediate-Mode** (sin árboles de widgets retenidos ni invalidación parcial de regiones). Todo el bucle vive en `App::run()` (`Tui.cpp:1319-1334`):

```cpp
void run() {
    while (!m_quit) {
        auto [w, h] = terminal_size();
        Screen s(w, h);
        if (w < 60 || h < 18) {
            s.text(1, 1, "Ventana muy pequeña: agrándala a 60x18 o más.", color::accent, w - 2);
            s.text(1, 2, "q para salir", color::dim, w - 2);
            s.flush(std::cout);
            if (is_key(read_key(), K::Esc, 'q')) m_quit = true;
            continue;
        }
        draw(s);
        s.flush(std::cout);
        on_key(read_key());
    }
}
```

Flujo de una actualización cuando el usuario pulsa, por ejemplo, `a` → `42` → `Enter` en `AVL`:

```mermaid
sequenceDiagram
    participant U as Usuario
    participant K as read_key()
    participant A as App::on_key()
    participant T as SearchTreeTab (AVL)
    participant S as Screen
    participant O as Terminal (stdout)

    U->>K: pulsa 'a'
    K-->>A: {Char, 'a'}
    A->>A: start_action('a') → m_mode = Input
    A->>S: draw(s) + draw_input(s)
    S->>O: flush() (muestra modal)

    U->>K: escribe "42" + Enter
    K-->>A: {Enter}
    A->>T: execute('a', "42") → m_tree.insert(42)
    T-->>A: Msg{"insert(42)", true}
    A->>A: log("AVL › insert(42)")
    A->>S: nuevo Screen(w, h) → draw(s)
    S->>T: render() → draw_tree() → visual::detail::draw(tree_view())
    S->>O: flush() (árbol rebalanceado + log actualizado)
```

**Ventaja clave de Immediate-Mode:** es **imposible** que la UI quede desincronizada con los datos del contenedor, porque en cada interacción toda la vista se deriva desde cero del estado real del contenedor. Y como el trabajo de componer ~4000 celdas toma menos de 1 milisegundo y el bucle duerme bloqueado en `read()`, el consumo de CPU en reposo es **0%**.

### 5.2 Redimensionamiento instantáneo sin polling (`SIGWINCH` sin `SA_RESTART`)

Un problema sutil de las TUIs bloqueantes en `read()` es: *¿qué pasa si el usuario agranda o achica la ventana de la terminal mientras el programa está dormido esperando una tecla?*

`TerminalGuard` resuelve esto de forma elegante en `Tui.cpp:185-188`:

```cpp
struct sigaction sa {};
sa.sa_handler = on_winch; // función vacía; NO se activa SA_RESTART
sigemptyset(&sa.sa_mask);
sigaction(SIGWINCH, &sa, nullptr);
```

1. Al redimensionar la ventana, el kernel envía la señal `SIGWINCH` al proceso.
2. Como `sa.sa_flags` **no** tiene `SA_RESTART`, el `read(STDIN_FILENO, &c, 1)` bloqueado se interrumpe inmediatamente devolviendo `-1` (con `errno == EINTR`).
3. `read_key()` ve `<= 0` y retorna `{K::None, 0}`.
4. `on_key({K::None, 0})` no altera ningún estado y retorna.
5. El bucle `while (!m_quit)` inicia la siguiente iteración, llama a `terminal_size()` (`ioctl(TIOCGWINSZ)`), obtiene las nuevas `(w, h)`, crea un nuevo `Screen(w, h)` y redibuja toda la interfaz adaptada al nuevo tamaño **al instante**.

---

## 6. Comparativa `Canvas` vs. `Screen` y guía para extender el sistema

### Comparativa técnica

| Aspecto | `visual::detail::Canvas` (`visualization.h`) | `Screen` (`Tui.cpp`) |
|---|---|---|
| Representación interna | `vector<vector<Cell>>` (filas irregulares, crece dinámicamente) | `vector<Cell>` plano de tamaño fijo `w * h` |
| Manejo de etiquetas | Texto entero en `row[x]` + celdas continuación `""` | 1 glifo UTF-8 por celda vía `glyphs()` |
| Clipping | No necesita (crece sin límite) | Estricto en `put()` y por rectángulo en `put_clipped()` |
| Coloreado | `Painter` (envuelve cada celda individualmente) | `flush()` con compresión SGR (solo emite cambio de estilo) |
| Salida | `print()` (secuencial) o `print_at_cursor()` (ancla `\033[s`) | `flush()` completo desde `\033[H` en 1 `write` |
| Destino | Cualquier `std::ostream` (TTY, archivo, `ostringstream`) | Siempre `std::cout` en pantalla alternativa (`\033[?1049h`) |

### Cómo añadir un nuevo contenedor al sistema visual

1. **Para `visualization.h` (salida por consola / demos):**
   - **Si es árbol binario:** añade `struct View` con `Handle`, `root()`, `child(h, side)`, `valid(h)`, `label(os, h)` y expón `tree_view()`.
   - **Si es árbol n-ario:** añade `struct View` con `children(h)` devolviendo un rango de `Handle` y expón `tree_view()`.
   - **Si es tabla:** expón `table_view()` que cumpla `TableView`.
   - **Si es secuencia:** basta con `begin()`, `end()` y `operator<<` de sus elementos.
   - Hereda un paquete de `traversalops.h` que incluya `VisualOp`: obtendrás `print_tree`, `print_linear`, `print_table` y `visualize` automáticamente.

2. **Para la TUI (`Tui.cpp`):**
   - Crea una subclase `MiContenedorTab final : public ContainerTab`.
   - Implementa `summary()`, `actions()`, `run(key, input)` y `render(Screen&, Rect)` (puedes reutilizar `draw_tree`, `draw_array`, `draw_chain` o escribir un renderizador propio con `put_clipped`).
   - Regístrala con `push_back(std::make_unique<MiContenedorTab>())` en el grupo correspondiente dentro de `App::App()` (`Tui.cpp:1277-1315`).

---

## 7. Referencia rápida de secuencias ANSI utilizadas

| Secuencia | Dónde se usa | Efecto |
|---|---|---|
| `\033[?1049h` / `\033[?1049l` | `TerminalGuard` | Activa / sale del buffer de pantalla alternativo. |
| `\033[?25l` / `\033[?25h` | `TerminalGuard` | Oculta / muestra el cursor de la terminal. |
| `\033[H` | `Screen::flush` | Mueve el cursor a `(1, 1)` sin borrar la pantalla. |
| `\033[s` / `\033[u` | `print_cursor`, `Canvas::print_at_cursor` | Guarda / restaura la posición del cursor. |
| `\033[nA` / `\033[nB` / `\033[nC` | `print_cursor`, `Canvas::print_at_cursor` | Mueve el cursor `n` filas arriba / abajo / columnas a la derecha. |
| `\033[0m` | `Painter`, `Screen::flush`, `TerminalGuard` | Resetea todos los atributos de color y estilo. |
| `\033[7m` | `Screen::flush`, `color::cursor` | Video inverso (intercambia fondo y texto). |
| `\033[38;5;Nm` / `\033[48;5;Nm` | `visual::style`, `color::*` | Color de texto / fondo de la paleta de 256 colores. |
