# Cómo se dibuja en la terminal: `visualization.h` y la TUI (`Tui.h` / `Tui.cpp`)

Este documento explica, paso a paso, cómo el proyecto convierte un contenedor (árbol, lista, vector, tabla) en caracteres que aparecen en la terminal. Cubre:

- `containers/visual/visualization.h`: el **motor de dibujo**. Dibuja una vez en un `std::ostream` (`cout`) y termina.
- `containers/visual/Tui.h` + `Tui.cpp`: la **interfaz interactiva** (`./main tui`). Redibuja la pantalla completa con cada tecla que pulsas.

> `docs/01_visualizacion.md` es una versión más antigua que todavía apunta a la ruta `containers/core/`. El archivo ahora vive en `containers/visual/`.

---

## Índice

1. [La idea central: dibujar primero en memoria y después imprimir](#1-la-idea-central-dibujar-primero-en-memoria-y-después-imprimir)
2. [Lo básico de la terminal: códigos ANSI, UTF-8 y celdas](#2-lo-básico-de-la-terminal-códigos-ansi-utf-8-y-celdas)
3. [`visualization.h` a fondo](#3-visualizationh-a-fondo)
   - 3.1 Concepts (el contrato)
   - 3.2 `ColorMode`, `Layout` y `style`
   - 3.3 `Painter`: color solo cuando corresponde
   - 3.4 `Canvas`: el lienzo en memoria
   - 3.5 `Box` y `layout()`: cómo se calcula la posición de cada nodo
   - 3.6 `paint_box()` y `draw()`: del árbol medido al lienzo
   - 3.7 Las tres disposiciones: Vertical, Sideways, Cursor
   - 3.8 Secuencias: `print_chain` y `print_cells`
   - 3.9 Tablas: `print_table`
   - 3.10 API pública y cómo llega a los contenedores
4. [La TUI a fondo (`Tui.h` / `Tui.cpp`)](#4-la-tui-a-fondo-tuih--tuicpp)
   - 4.1 Arquitectura general
   - 4.2 `TerminalGuard`: modo raw y pantalla alternativa
   - 4.3 `read_key()`: de bytes a teclas
   - 4.4 `glyphs()`: cortar UTF-8 en columnas
   - 4.5 `Screen`: el framebuffer de texto
   - 4.6 `flush()`: de la memoria a la terminal en una escritura
   - 4.7 El puente entre los dos archivos: `draw_tree`
   - 4.8 `draw_array` y `draw_chain`
   - 4.9 `ContainerTab` y las pestañas concretas
   - 4.10 `App`: diseño de pantalla, modos y bucle principal
   - 4.11 Manejo de teclado (`on_key`)
5. [Comparación `Canvas` frente a `Screen`](#5-comparación-canvas-frente-a-screen)
6. [Limitaciones conocidas](#6-limitaciones-conocidas)
7. [Resumen de secuencias ANSI usadas](#7-resumen-de-secuencias-ansi-usadas)

---

## 1. La idea central: dibujar primero en memoria y después imprimir

Una terminal no tiene una función `dibujar_linea(x1, y1, x2, y2)`. Solo recibe **un flujo de bytes** que escribe de izquierda a derecha y de arriba abajo. Para dibujar un árbol tendrías que saber, antes de imprimir la primera línea, dónde va cada nodo de cada nivel.

Por eso los dos archivos siguen el mismo patrón:

```mermaid
flowchart LR
    A["Contenedor<br/>(BST, Heap, Lista...)"] --> B["Calcular posiciones<br/>(layout)"]
    B --> C["Escribir en una matriz<br/>de celdas EN MEMORIA<br/>(Canvas / Screen)"]
    C --> D["Recorrer la matriz<br/>fila por fila"]
    D --> E["Emitir texto +<br/>códigos ANSI de color"]
    E --> F["Terminal"]
```

| | `visualization.h` | `Tui.cpp` |
|---|---|---|
| Matriz en memoria | `detail::Canvas` (crece según haga falta) | `Screen` (tamaño fijo = tamaño de la terminal) |
| Destino | cualquier `std::ostream` | siempre `std::cout`, en la pantalla alternativa |
| ¿Cuándo se imprime? | una vez, al terminar de componer | en cada iteración del bucle (una por tecla) |
| ¿Interactivo? | no | sí (modo raw, lee teclas) |

La TUI **reutiliza** el motor de árboles de `visualization.h`: pide un `Canvas` y copia sus celdas dentro de su `Screen` (sección 4.7).

---

## 2. Lo básico de la terminal: códigos ANSI, UTF-8 y celdas

### 2.1 Secuencias de escape ANSI

Una secuencia empieza con el byte `ESC` (`\033`, 27 decimal) seguido de `[`. La terminal **no la muestra**, la interpreta como una orden:

```
\033[1;36m   →  "a partir de aquí: negrita (1) + cian (36)"
\033[0m      →  "quita todos los estilos"
\033[H       →  "lleva el cursor a la fila 1, columna 1"
\033[5A      →  "sube el cursor 5 filas"
```

Así se colorea un texto:

```
"\033[" + "1;36" + "m" + "(50,1)" + "\033[0m"
 └─ abre color ─┘          └texto┘   └cierra┘
```

En el código, los colores se guardan **solo como el código interno** (`"1;36"`) en un `std::string_view`. El `\033[` y la `m` se añaden al imprimir.

Códigos que aparecen en el proyecto:

| Código | Significado |
|---|---|
| `0` | reset |
| `1` | negrita |
| `2` | tenue |
| `7` | video inverso (intercambia el color de fondo y el del texto) |
| `31..37` | color de texto (rojo, verde, amarillo, azul, magenta, cian, blanco) |
| `91..97` | color de texto brillante |
| `44` | fondo azul |
| `38;5;N` | color N de la paleta de 256 colores (240 y 245 son grises) |

### 2.2 UTF-8 y "una celda = un carácter"

Los caracteres de caja (`┌ ─ ┴ │ ╭ ━`) **no son ASCII**: cada uno ocupa **3 bytes** en UTF-8, aunque en pantalla ocupa **1 columna**.

```
"─"  =  E2 94 80        (3 bytes, 1 columna)
"A"  =  41              (1 byte,  1 columna)
"…"  =  E2 80 A6        (3 bytes, 1 columna)
```

Por eso ninguna de las dos matrices guarda un `char` por celda: **cada celda guarda un `std::string`**, que puede tener de 1 a 4 bytes (o estar vacío, ver 3.4).

---

## 3. `visualization.h` a fondo

Todo vive en `namespace visual`. Los detalles internos están en `visual::detail`.

```mermaid
flowchart TB
    subgraph publico["API pública (namespace visual)"]
        PT["print_tree(os, view, layout)"]
        PL["print_linear(os, c)"]
        PTB["print_table(os, view)"]
    end
    subgraph detail["visual::detail"]
        PV["print_vertical"] --> DR["draw → Canvas"]
        PC["print_cursor"] --> DR
        PS["print_sideways → sideways (recursiva)"]
        DR --> LY["layout → Box"]
        DR --> PB["paint_box"]
        PV -. "no cabe" .-> PS
        PC -. "no cabe" .-> PS
        CH["print_chain"]
        CE["print_cells"]
    end
    PT -->|Vertical| PV
    PT -->|Sideways| PS
    PT -->|Cursor| PC
    PL -->|LinkedView| CH
    PL -->|otro caso| CE
    PAINT["Painter"] -.-> PV & PS & PC & CH & CE
```

### 3.1 Concepts (el contrato)

`visualization.h` **no incluye ningún contenedor**. Solo define *qué preguntas* debe saber responder algo para poder dibujarlo. Esto se hace con concepts de C++20.

#### `TreeView`: una vista de árbol

```cpp
template <class V>
concept TreeView = requires(const V& v, typename V::Handle h, std::ostream& os) {
    { v.root() } -> std::same_as<typename V::Handle>;
    { v.child(h, true) } -> std::same_as<typename V::Handle>;
    { v.valid(h) } -> std::convertible_to<bool>;
    v.label(os, h);
};
```

| Miembro | Qué responde |
|---|---|
| `Handle` | El tipo que identifica un nodo: un puntero, un índice, lo que sea |
| `root()` | ¿Cuál es la raíz? |
| `child(h, side)` | ¿Cuál es el hijo izquierdo (`false`) o derecho (`true`)? |
| `valid(h)` | ¿Este handle es un nodo real o "nada"? |
| `label(os, h)` | Escribe el texto del nodo en un stream |

Lo bueno de este diseño es que **el mismo algoritmo dibuja árboles con punteros y árboles guardados en arreglos**:

```cpp
// binarytree.h: un nodo es un puntero
struct View {
    using Handle = const Node*;
    Handle root() const                 { return tree->m_root; }
    Handle child(Handle n, bool s) const { return n->m_pChild[s]; }
    bool   valid(Handle n) const         { return n != nullptr; }
    ...
};

// Heap.h: un nodo es un índice del arreglo
struct View {
    using Handle = size_t;
    Handle root() const                  { return 0; }
    Handle child(Handle i, bool s) const { return 2 * i + 1 + s; }   // 2i+1 / 2i+2
    bool   valid(Handle i) const         { return i < data->size(); }
    ...
};
```

```
Heap en memoria:   [ 8 | 15 | 30 | 40 ]      La View lo "ve" como:        8
                     0    1    2    3                                    ┌┴─┐
child(0,false)=1, child(0,true)=2                                       15   30
child(1,false)=3, child(1,true)=4 → valid(4)=false                     ┌┘
                                                                       40
```

#### Los otros concepts

| Concept | Requisito | Lo usa |
|---|---|---|
| `HasTreeView<C>` | `c.tree_view()` devuelve un `TreeView` | `VisualOp::print_tree` |
| `LinearView<C>` | tiene `begin()`, `end()` y `os << *begin()` | `print_linear` |
| `PrintableView<C>` | tiene `c.print(os)` | `VisualOp::visualize` |
| `TableView<V>` | `rows()`, `cols()`, `col_header(c)`, `cell_text(r, c)` | `print_table` |
| `HasTableView<C>` | `c.table_view()` devuelve un `TableView` | `VisualOp::print_table` |
| `LinkedView<C>` | `LinearView` + `C::Node` tiene `m_pNext` | elegir flechas en vez de celdas |
| `DoubleLinkedView<C>` | `LinkedView` + `m_pPrev` | flecha `<->` en vez de `->` |
| `CircularView<C>` | `LinkedView` + `C::is_circular == true` | terminar en "(vuelve a head)" |

Los concepts forman una jerarquía:

```mermaid
flowchart BT
    LinkedView --> LinearView
    DoubleLinkedView --> LinkedView
    CircularView --> LinkedView
    HasTreeView --> TreeView
    HasTableView --> TableView
```

Como se comprueban en **tiempo de compilación** (`if constexpr`), elegir entre flechas y celdas no cuesta nada en tiempo de ejecución.

### 3.2 `ColorMode`, `Layout` y `style`

```cpp
enum class ColorMode { Auto, Always, Never };
enum class Layout { Vertical, Sideways, Cursor };
inline ColorMode color_mode = ColorMode::Auto;   // variable global
```

`namespace style` guarda los colores de cada parte del dibujo:

| Constante | Código | Uso |
|---|---|---|
| `edge` | `2;37` | líneas y bordes (gris tenue) |
| `value` | `1;36` | valores (cian negrita) |
| `index` | `2;33` | índices debajo de las celdas |
| `head` | `1;32` | palabra `head` |
| `end` | `1;31` | `null` |
| `loop` | `1;35` | `(vuelve a head)` |
| `levels[6]` | `93, 96, 92, 95, 94, 91` | un color por nivel del árbol (se repiten cada 6 niveles) |

Todos son `std::string_view` que apuntan a literales `constexpr`. Viven durante todo el programa, así que las celdas pueden guardar el `string_view` sin copiar el texto y sin riesgo de punteros colgantes.

### 3.3 `Painter`: color solo cuando corresponde

```cpp
class Painter {
public:
    explicit Painter(const std::ostream& os) : m_on(enabled(os)) {}
    std::string operator()(std::string_view code, std::string_view text) const;
    static std::string_view level_code(std::size_t depth);
    std::string level(std::size_t depth, std::string_view text) const;
private:
    static bool enabled(const std::ostream& os);
    bool m_on;
};
```

Al construirlo, `Painter` decide **una sola vez** si habrá color:

```mermaid
flowchart TD
    S["enabled(os)"] --> A{"color_mode != Auto?"}
    A -- sí --> R1["devuelve color_mode == Always"]
    A -- no --> B{"¿existe la variable<br/>de entorno NO_COLOR?"}
    B -- sí --> R2["false"]
    B -- no --> C{"¿os es cout y stdout es TTY?<br/>¿o cerr y stderr es TTY?"}
    C -- sí --> R3["true"]
    C -- no --> R4["false (archivo, stringstream, pipe)"]
```

`isatty(fileno(stdout))` pregunta al sistema operativo si la salida estándar es una terminal real. Si haces `./main avl > salida.txt`, no lo es, y el archivo queda sin códigos ANSI.

Después, `paint(code, text)` envuelve el texto o lo deja igual:

```cpp
if (!m_on || code.empty() || text.empty()) return std::string(text);
return "\033[" + std::string(code) + 'm' + std::string(text) + "\033[0m";
```

`level_code(depth)` devuelve `style::levels[depth % 6]`: así se colorea cada nivel del árbol.

### 3.4 `Canvas`: el lienzo en memoria

Es la estructura más importante del archivo. Es una **matriz dispersa de celdas** que crece según se escribe.

```cpp
class Canvas {
public:
    struct Cell {
        std::string text = " ";       // lo que se imprime en esa columna
        std::string_view style;       // código ANSI (puede estar vacío)
        bool blank() const { return text == " "; }
    };
    void label(x, y, text, style);    // escribe una etiqueta
    void glyph(x, y, g, style);       // escribe un solo símbolo
    void hline(from, to, y, g, style);
    const std::vector<std::vector<Cell>>& rows() const;
    std::size_t height() const;
    std::size_t width() const;        // ancho de la fila más larga
    void print(std::ostream&, const Painter&) const;
    void print_at_cursor(std::ostream&, const Painter&) const;
private:
    std::vector<std::vector<Cell>> m_rows;
    std::vector<Cell>& row_at(y, width);
    ...
};
```

#### Organización en memoria

`m_rows` es un `vector` de filas, y **cada fila puede tener una longitud distinta**:

```
m_rows
 ├─ [0] → [ " " ][ " " ][ " " ][ "(50,1)" ][ "" ][ "" ][ "" ][ "" ][ "" ]
 ├─ [1] → [ " " ][ "┌" ][ "─" ][ "─" ][ "┴" ][ "─" ][ "─" ][ "┐" ]
 └─ [2] → [ "(30,2)" ][ "" ][ "" ][ "" ][ "" ][ "" ][ " " ][ "(70,3)" ] ...
```

`row_at(y, width)` hace el crecimiento automático: si la fila `y` no existe, agrega filas; si la fila es más corta que `width`, la amplía con celdas `" "`.

```cpp
if (m_rows.size() <= y) m_rows.resize(y + 1);
auto& row = m_rows[y];
if (row.size() < width) row.resize(width);
return row;
```

#### El truco de `label()`: una celda con el texto y continuaciones vacías

```cpp
void label(x, y, text, style) {
    auto& row = row_at(y, x + text.size());
    row[x] = {std::string(text), style};        // el texto entero en la primera celda
    for (i = 1; i < text.size(); ++i)
        row[x + i] = {"", style};               // las demás quedan "vacías pero ocupadas"
}
```

Para `label(3, 0, "(50,1)")`:

```
 x:     0     1     2       3       4    5    6    7    8
      ┌───┬───┬───┬────────┬────┬────┬────┬────┬────┐
y=0   │ ␠ │ ␠ │ ␠ │"(50,1)"│ "" │ "" │ "" │ "" │ "" │
      └───┴───┴───┴────────┴────┴────┴────┴────┴────┘
                   ▲ celda real   ▲ continuaciones: ocupan columna, imprimen nada
```

Así:

- La etiqueta se guarda **completa** en una sola celda, de modo que el `Painter` la colorea con **un solo** par `\033[...m ... \033[0m`.
- Las continuaciones `""` hacen que la fila mida en **celdas** lo mismo que en **columnas de pantalla**. Al imprimirlas no salen caracteres, pero no son `blank()` (porque `"" != " "`), así que cuentan como "tinta".

`glyph()` escribe un solo símbolo de caja (`┌`, `─`...) en **una** celda, aunque ocupe 3 bytes. `hline()` repite `glyph()` desde `from` hasta `to`.

#### Imprimir: `print()` y `print_row()`

```cpp
void print_row(os, paint, y, skip_leading = false) const {
    const auto& row = m_rows[y];
    auto last = find_if(row.rbegin(), row.rend(), not blank).base(); // recorta espacios finales
    for (auto it = skip_leading ? row.begin() + first_ink(row) : row.begin(); it < last; ++it)
        os << paint(it->style, it->text);
    if (!skip_leading) os << '\n';
}
```

1. Busca desde el final la última celda con tinta. Los espacios del final no se imprimen.
2. Recorre la fila y aplica `paint(style, text)` a cada celda.
3. Agrega `\n`.

### 3.5 `Box` y `layout()`: cómo se calcula la posición de cada nodo

Esto es lo más difícil del archivo. El objetivo es que **cada padre quede centrado sobre sus hijos** y que **los subárboles hermanos queden lo más juntos posible sin solaparse**. Es una versión simplificada del algoritmo de Reingold–Tilford, que trabaja con **contornos**.

```cpp
struct Box {
    std::string text;                                  // etiqueta del nodo
    std::ptrdiff_t dx = 0;                             // desplazamiento de este subárbol respecto al padre
    std::ptrdiff_t x  = 0;                             // columna donde empieza la etiqueta (coordenadas locales)
    std::vector<std::pair<ptrdiff_t, ptrdiff_t>> contour; // por nivel: [columna mínima, columna máxima]
    std::vector<Box> kids;                             // 0, 1 o 2 hijos ya medidos
    std::ptrdiff_t center() const { return x + text.size() / 2; }
};
```

`layout()` es **recursivo y post-orden**: primero mide a los hijos y después decide dónde va el padre.

#### Contorno

El contorno guarda, **para cada nivel bajo este nodo**, qué columnas ocupa el subárbol:

```
        B           contour[0] = (1, 1)    ← nivel del propio nodo
       ┌┴┐
       A C          contour[1] = (0, 2)    ← nivel de los hijos
```

#### Paso 1: medir a los hijos

```cpp
Box box{label(v, h)};
for (bool right : {false, true})
    if (auto c = v.child(h, right); v.valid(c)) {
        box.kids.push_back(layout(v, c));     // recursión
        only_right = right && box.kids.size() == 1;
    }
```

`only_right` indica que el único hijo es el derecho (para inclinar la línea hacia el lado correcto).

#### Paso 2: separar los dos hijos (si hay dos)

```cpp
auto shift = numeric_limits<ptrdiff_t>::min();
for (i = 0; i < min(l.contour.size(), r.contour.size()); ++i)
    shift = max(shift, l.contour[i].second + 2 - r.contour[i].first);
r.dx = shift;
center = (l.center() + r.dx + r.center()) / 2;
```

Al principio, los dos subárboles se dibujarían uno encima del otro (ambos empiezan en la columna 0 de su sistema local). Para **cada nivel que comparten**, se calcula cuánto hay que mover el derecho para que quede **al menos 2 columnas** a la derecha del borde derecho del izquierdo (es decir, con 1 columna libre entre ambos). Se toma el **máximo**: el nivel más "conflictivo" manda.

```
  Contornos de los subárboles antes de mover el derecho:

  nivel 0:   L: [0 ........ 5]        R: [0 ..... 3]
  nivel 1:   L: [0 .. 2]               R: [0 ........ 6]
  nivel 2:   L: [0 ........... 8]

  shift = max( 5+2-0 , 2+2-0 ) = 7        ← el nivel 2 no se compara (R no llega hasta ahí)

  Después de r.dx = 7:
  nivel 0:   L: [0 ........ 5] ␠ R: [7 ..... 10]
  nivel 1:   L: [0 .. 2]          R: [7 ........ 13]
```

Como solo se comparan los niveles que **ambos** tienen, un subárbol profundo y estrecho puede quedar parcialmente "debajo" de su hermano sin chocar. Por eso el dibujo es compacto.

El centro del padre es el **punto medio entre los centros de los dos hijos** (el derecho ya desplazado).

#### Paso 3: un solo hijo

```cpp
center = box.kids[0].center() + (only_right ? -2 : 2);
```

El padre se pone 2 columnas a la derecha (si el hijo es izquierdo) o a la izquierda (si es derecho) del centro del hijo, para que la línea salga inclinada:

```
  hijo izquierdo:     B          hijo derecho:   B
                    ┌─┘                          └─┐
                    A                              C
```

#### Paso 4: contorno propio

```cpp
box.x = center - width / 2;
box.contour.push_back({box.x, box.x + width - 1});        // nivel 0: el propio nodo
for (const auto& k : box.kids)
    for (i = 0; i < k.contour.size(); ++i) {
        pair range{k.contour[i].first + k.dx, k.contour[i].second + k.dx};
        // nivel i+1 = unión de los contornos de los hijos en el nivel i
        if (box.contour.size() <= i + 1) box.contour.push_back(range);
        else box.contour[i + 1] = {min(...first), max(...second)};
    }
```

El contorno del padre es: su propia etiqueta en el nivel 0, y en cada nivel inferior la **unión** de los contornos de los hijos (ya movidos con `dx`).

> `x` puede quedar **negativo**: si el hijo izquierdo es más ancho que el padre, el padre se centra y el borde izquierdo del árbol queda a la izquierda de la columna 0. `draw()` lo corrige al final.

#### Ejemplo completo trazado a mano

Árbol: `B` con hijos `A` y `C` (etiquetas de 1 carácter):

```
layout(A):  hoja → x=0, contour=[(0,0)]
layout(C):  hoja → x=0, contour=[(0,0)]
layout(B):
   shift = (0 + 2) - 0 = 2           → C.dx = 2
   center = (A.center=0 + 2 + C.center=0) / 2 = 1
   x = 1 - 0 = 1
   contour = [(1,1), (0,2)]
```

### 3.6 `paint_box()` y `draw()`: del árbol medido al lienzo

```cpp
template <TreeView V> Canvas draw(const V& v) {
    Canvas canvas;
    auto box = layout(v, v.root());
    auto left = ranges::min(box.contour, {}, &pair::first).first;  // columna más a la izquierda
    paint_box(canvas, box, -left, 0);                                // mueve todo para que empiece en 0
    return canvas;
}
```

`paint_box` recorre el `Box` en **pre-orden** acumulando el desplazamiento absoluto `ox`:

```cpp
void paint_box(Canvas& canvas, const Box& b, ptrdiff_t ox, size_t depth) {
    ox += b.dx;                                   // coordenadas locales → absolutas
    auto y = 2 * depth;                           // cada nivel ocupa 2 filas: nodo + líneas
    canvas.label(ox + b.x, y, b.text, Painter::level_code(depth));
    if (b.kids.empty()) return;

    auto c = ox + b.center(), lo = c, hi = c;
    for (const auto& k : b.kids) {
        paint_box(canvas, k, ox, depth + 1);      // recursión
        lo = min(lo, ox + k.dx + k.center());
        hi = max(hi, ox + k.dx + k.center());
    }
    canvas.hline(lo, hi, y + 1, "─", edge);       // 1) barra horizontal completa
    if (lo < c) canvas.glyph(lo, y + 1, "┌", edge);   // 2) esquina izquierda
    if (hi > c) canvas.glyph(hi, y + 1, "┐", edge);   // 3) esquina derecha
    canvas.glyph(c, y + 1, lo < c && hi > c ? "┴" : lo < c ? "┘" : "└", edge); // 4) unión con el padre
}
```

Las filas pares contienen nodos y las impares contienen conexiones:

```
 y=0  ·  ·  ·  ·  ·  ·  ·  ·  ·  ·(50,1)                ← depth 0
 y=1  ·  ·  ·  ·  ·  · ┌──────┴──────┐                  ← conectores
 y=2  ·  ·  · (30,2)  ·  ·  ·  ·  (70,3)                ← depth 1
 y=3  ·  ·  · ┌──┴───┐  ·  ·  · ┌──┴───┐
 y=4  (20,4) (40,5) (60,6) (80,7)                       ← depth 2
```

El conector se dibuja **en capas**: primero una barra `───────` entre los centros de los hijos y después se **sobrescriben** las esquinas y la unión. Como el `Canvas` es una matriz, sobrescribir una celda es simplemente asignarla de nuevo.

```
paso 1 (hline):     ─────────────
paso 2/3:           ┌───────────┐
paso 4 (c):         ┌─────┴─────┐
```

Casos del glifo de unión `c`:

| Hijos | `lo < c` | `hi > c` | Glifo |
|---|---|---|---|
| dos | sí | sí | `┴` |
| solo izquierdo | sí | no | `┘` |
| solo derecho | no | sí | `└` |

**Salida real** (BST con 50, 30, 70, 20, 40, 60, 80; la etiqueta es `(valor,ref)`):

```
          (50,1)
      ┌──────┴──────┐
   (30,2)        (70,3)
   ┌──┴───┐      ┌──┴───┐
(20,4) (40,5) (60,6) (80,7)
```

MinHeap con 40, 15, 30, 8 (se ve el caso de un solo hijo izquierdo):

```
     (8,11)
     ┌──┴───┐
  (15,9) (30,10)
   ┌─┘
(40,8)
```

### 3.7 Las tres disposiciones: Vertical, Sideways, Cursor

```cpp
template <TreeView V> void print_tree(ostream& os, const V& v, Layout layout = Layout::Vertical) {
    if (!v.valid(v.root())) return;               // árbol vacío: no imprime nada
    switch (layout) {
    case Layout::Vertical: detail::print_vertical(os, v); break;
    case Layout::Sideways: detail::print_sideways(os, v); break;
    case Layout::Cursor:   detail::print_cursor(os, v);   break;
    }
}
```

#### Vertical (con plan B automático)

```cpp
auto canvas = draw(v);
if (!fits(os, canvas)) return print_sideways(os, v);
canvas.print(os, Painter(os));
```

`fits()` usa `terminal_width()`, que le pregunta al kernel el tamaño de la ventana:

```cpp
winsize ws{};
if (fd >= 0 && isatty(fd) && ioctl(fd, TIOCGWINSZ, &ws) == 0) return ws.ws_col;
return 0;    // no es una terminal → "cabe siempre"
```

`ioctl(TIOCGWINSZ)` devuelve las filas y columnas de la terminal. Si el árbol es más ancho que la ventana, en lugar de imprimir líneas cortadas se cambia a la versión tumbada, que crece hacia abajo y no hacia los lados.

#### Sideways (tumbado, sin lienzo)

Esta disposición **no usa `Canvas`**: imprime directo al stream, una línea por nodo. Hace un recorrido **in-orden invertido** (derecha, nodo, izquierda), de modo que la rama derecha queda arriba:

```cpp
void sideways(os, paint, v, h, prefix, dir, depth) {
    if (!v.valid(h)) return;
    sideways(..., v.child(h, true),  prefix + (dir == 0 ? "│     " : "      "), 1, depth + 1);
    os << paint(edge, prefix + (dir ? "┌──── " : "└──── "));
    os << paint.level(depth, label(v, h)) << '\n';
    sideways(..., v.child(h, false), prefix + (dir == 1 ? "│     " : "      "), 0, depth + 1);
}
```

`dir` indica de qué lado cuelga el nodo: `1` derecho (conector `┌────`), `0` izquierdo (`└────`), `-1` raíz (sin conector).

La clave es el **prefijo**: cada nivel le agrega 6 columnas. Se agrega `"│     "` cuando hay que **seguir la línea vertical**, es decir, cuando bajamos al lado opuesto del que vinimos (la línea del padre tiene que cruzar hasta su otro hijo). En otro caso se agregan 6 espacios.

```
      ┌──── (80,7)          prefijo "      " (70 cuelga arriba, 80 también arriba: no cruza)
┌──── (70,3)
│     └──── (60,6)          prefijo "│     " (70 cuelga arriba, 60 abajo: la línea de 50 cruza)
(50,1)
│     ┌──── (40,5)
└──── (30,2)
      └──── (20,4)
```

`print_sideways` trata la raíz aparte. Cuenta los nodos de cada lado (`count`) y, si un lado tiene menos, imprime líneas de relleno `│` para que la raíz quede más centrada verticalmente.

#### Cursor (redibujar "en su sitio")

Sirve para las demos animadas: dibujar el árbol varias veces en el mismo lugar sin borrar lo que hay alrededor.

```cpp
auto rows = canvas.height();
os << std::string(rows, '\n')        // 1) reserva `rows` líneas (si estás al final, la terminal hace scroll)
   << "\033[" << rows << 'A'         // 2) sube el cursor `rows` filas
   << "\033[s";                      // 3) GUARDA la posición del cursor
canvas.print_at_cursor(os, paint);   // 4) pinta cada fila
os << "\033[u\033[" << rows << 'B' << '\r' << std::flush;  // 5) vuelve y baja al final
```

`print_at_cursor` coloca cada fila de forma absoluta respecto a la posición guardada:

```cpp
for (y = 0; y < height(); ++y) {
    os << "\033[u";                                   // restaura cursor (esquina superior izquierda)
    if (y > 0) os << "\033[" << y << 'B';             // baja y filas
    if (auto x = first_ink(m_rows[y]); x > 0)
        os << "\033[" << x << 'C';                    // avanza x columnas SIN escribir espacios
    print_row(os, paint, y, true);                    // imprime desde la primera tinta
}
```

```
          ESC[s guarda aquí ↓
                            ●·······(50,1)          ← ESC[u, ESC[8C, "(50,1)"
                            ····┌─────┴─────┐       ← ESC[u, ESC[1B, ESC[4C, ...
                            (30,2)       (70,3)     ← ESC[u, ESC[2B, ...
```

Como se **mueve el cursor** con `ESC[nC` en lugar de imprimir espacios a la izquierda, lo que ya estaba en esas columnas se conserva.

### 3.8 Secuencias: `print_chain` y `print_cells`

```cpp
template <LinearView C> void print_linear(ostream& os, const C& c) {
    if constexpr (LinkedView<C>) detail::print_chain(os, c);   // tiene m_pNext
    else                         detail::print_cells(os, c);   // vector, arreglo
}
```

#### `print_chain`: streaming directo

No usa lienzo: va escribiendo en el stream mientras recorre con el iterador.

```cpp
std::string arrow = paint(edge, DoubleLinkedView<C> ? " <-> " : " -> ");
os << paint(head, "head");
for (auto it = c.begin(); it != c.end(); ++it) os << arrow << paint(value, to_text(*it));
if constexpr (CircularView<C>) os << arrow << paint(loop, "(vuelve a head)");
else                           os << arrow << paint(end, "null");
```

```
head <-> (1,16) <-> (2,17) <-> (3,15) <-> null
```

#### `print_cells`: cuatro strings en paralelo

Construye **cuatro líneas a la vez** (tapa, valores, base, índices) recorriendo los elementos una sola vez:

```
top    = "┌─────────┬─────────┬──────────┐"
middle = "│ (10,12) │ (20,13) │ (300,14) │"
bottom = "└─────────┴─────────┴──────────┘"
index  = "     0         1         2      "
```

Para cada celda `i`, `width = len(texto) + 2` (un espacio de margen a cada lado):

- `top += repeat("─", width) + (último ? "┐" : "┬")`
- `middle += " " + valor + " " + "│"`
- `bottom` igual que `top`, pero con `┘` / `┴`
- `index` centra el número: `pad = width - len(número)`, deja `pad/2` espacios a la izquierda y el resto a la derecha.

`repeat()` concatena un string n veces. Hace falta porque `std::string(n, c)` solo repite un `char`, y `"─"` tiene 3 bytes.

### 3.9 Tablas: `print_table`

Para `Spreadsheet` (vía `table_view()`):

1. `check_table_bounds` lanza `std::length_error` si hay más de `max_table_cells = 100'000` celdas, para no colgar la terminal.
2. Calcula **un ancho común** para todas las columnas: el máximo entre 10, los encabezados y el texto de todas las celdas.
3. Imprime con `std::setw` (alineado a la derecha). Ejemplo ilustrativo; el formato exacto de los números depende de `cell_text`:

```
     |         A |         B |         C |
-----+-----------+-----------+-----------+
   1 |        10 |         5 |        15 |
   2 |        20 |       110 | 11.666667 |
```

Esta función no usa color ni `Canvas`; es la más simple de las tres.

### 3.10 API pública y cómo llega a los contenedores

El mixin `VisualOp` (`containers/core/traversalops.h`) convierte las funciones libres en métodos:

```cpp
class VisualOp {
    template <class Self> requires visual::HasTreeView<Self>
    void print_tree(this const Self& self, std::ostream& os, visual::Layout layout = Vertical) {
        auto lock = LockedTraversal::guard(self);         // bloquea el contenedor mientras se dibuja
        visual::print_tree(os, self.tree_view(), layout);
    }
    // print_linear, print_table, visualize ...
};
```

Usa *deducing this* (C++23, `this const Self& self`) para que el mixin conozca el tipo real del contenedor sin CRTP.

```mermaid
sequenceDiagram
    participant U as Código usuario
    participant T as BinarySearchTree (VisualOp)
    participant V as visual::print_tree
    participant D as detail::draw
    participant C as Canvas
    participant O as std::cout

    U->>T: t.print_tree(cout)
    T->>T: lock = guard(self)
    T->>V: print_tree(cout, tree_view(), Vertical)
    V->>D: draw(view)
    D->>D: layout(view, root) (recursivo) → Box
    D->>C: paint_box(...) → label / glyph / hline
    D-->>V: Canvas
    V->>V: fits(cout, canvas)?
    V->>C: canvas.print(cout, Painter(cout))
    C->>O: texto + ESC[...m por celda
```

---

## 4. La TUI a fondo (`Tui.h` / `Tui.cpp`)

`Tui.h` expone una sola función:

```cpp
void RunTUI();
```

Todo lo demás está en un `namespace { ... }` anónimo dentro de `Tui.cpp`, así que nada de eso es visible fuera de ese archivo. `main.cpp` la llama con `./main tui`.

### 4.1 Arquitectura general

```mermaid
flowchart TB
    RUN["RunTUI()"] --> TTY{"¿stdin y stdout<br/>son TTY?"}
    TTY -- no --> ERR["mensaje en cerr y return"]
    TTY -- sí --> G["TerminalGuard guard<br/>(raw + pantalla alterna)"]
    G --> APP["App().run()"]

    subgraph loop["Bucle de App::run()"]
        direction TB
        L1["terminal_size()"] --> L2["Screen s(w, h)<br/>(nuevo, vacío)"]
        L2 --> L3["draw(s)<br/>sidebar · main · log · keybar · modales"]
        L3 --> L4["s.flush(cout)<br/>UNA escritura"]
        L4 --> L5["read_key()<br/>(bloquea)"]
        L5 --> L6["on_key(ev)<br/>modifica estado"]
        L6 --> L1
    end
    APP --> loop
    loop -- m_quit --> END["~TerminalGuard restaura la terminal"]
```

Es un diseño **immediate mode**: no se guarda qué hay en pantalla ni se calculan diferencias. En cada vuelta se **reconstruye toda la pantalla desde el estado** (`App` + pestañas) y se imprime completa. Así el código es simple, y como solo se redibuja al pulsar una tecla, el costo no importa.

Tipos principales:

| Tipo | Rol |
|---|---|
| `Rect` | rectángulo `{x, y, w, h}` en celdas de pantalla |
| `color::*` | estilos ANSI de la TUI |
| `Screen` | framebuffer `w × h` de celdas |
| `TerminalGuard` | RAII: modo raw + pantalla alternativa |
| `KeyEvent` / `K` | tecla ya decodificada |
| `Msg` | resultado de una acción (`text`, `ok`) para el registro |
| `Action` | tecla + etiqueta + texto a pedir (vacío = sin entrada) |
| `ContainerTab` | interfaz abstracta de cada contenedor mostrado |
| `VectorTab`, `LinkedListTab<T>`, `HeapTab<T>`, `SearchTreeTab<T>`, `HashTableTab`, `MerkleTab`, `SpreadsheetTab` | implementaciones |
| `Group` | grupo de pestañas (Listas, Árboles, Tablas) + selección |
| `Mode` | `Normal`, `Input` (pidiendo texto), `Help` |
| `App` | estado global, dibujo y manejo de teclas |

### 4.2 `TerminalGuard`: modo raw y pantalla alternativa

Por defecto la terminal está en **modo canónico**: acumula lo que escribes hasta que pulsas Enter, muestra cada tecla (eco) y convierte Ctrl+C en una señal. Una TUI necesita **cada tecla al instante y sin eco**.

```cpp
TerminalGuard() {
    tcgetattr(STDIN_FILENO, &m_orig);            // guarda la configuración original
    termios raw = m_orig;
    raw.c_lflag &= ~(ICANON | ECHO | ISIG);      // sin línea, sin eco, sin señales
    raw.c_cc[VMIN] = 1;                          // read() espera al menos 1 byte
    raw.c_cc[VTIME] = 0;                         // sin timeout
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw);

    struct sigaction sa{};
    sa.sa_handler = on_winch;                    // handler vacío
    sigaction(SIGWINCH, &sa, nullptr);           // SIN SA_RESTART

    std::cout << "\033[?1049h"                   // entra a la pantalla alternativa
              << "\033[?25l" << std::flush;      // oculta el cursor
}
~TerminalGuard() {
    std::cout << "\033[0m\033[?25h\033[?1049l" << std::flush;  // reset, muestra cursor, vuelve
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &m_orig);                // restaura termios
}
```

| Flag quitado | Efecto |
|---|---|
| `ICANON` | `read()` devuelve cada byte apenas llega, sin esperar a Enter |
| `ECHO` | las teclas no se escriben solas en pantalla |
| `ISIG` | Ctrl+C llega como el byte `3` en vez de matar el proceso; `on_key` lo trata como salir (`ev.ch == 3`), y el destructor restaura la terminal |

**Pantalla alternativa (`?1049h`)**: es un segundo búfer de pantalla, el mismo que usan `vim` o `less`. Al salir (`?1049l`) vuelve a aparecer tu terminal tal como estaba antes.

**El truco de `SIGWINCH`**: cuando cambias el tamaño de la ventana, el kernel envía `SIGWINCH`. El handler está vacío, pero como se registra **sin `SA_RESTART`**, el `read()` bloqueado en `read_key()` **se interrumpe** (devuelve `-1` con `EINTR`). Entonces `read_key()` devuelve `KeyEvent{}` (tipo `None`), `on_key` no hace nada, el bucle vuelve a empezar, lee el nuevo tamaño con `terminal_size()` y redibuja. Así se adapta al tamaño sin usar hilos ni polling.

Al ser RAII, el destructor restaura la terminal aunque se lance una excepción.

### 4.3 `read_key()`: de bytes a teclas

Las flechas no son un solo byte. La terminal envía **tres**: `ESC [ A`.

| Tecla | Bytes |
|---|---|
| ↑ | `1B 5B 41` (`ESC [ A`) |
| ↓ | `ESC [ B` |
| → | `ESC [ C` |
| ← | `ESC [ D` |
| Esc sola | `1B` |
| Enter | `0D` o `0A` |
| Tab | `09` |
| Retroceso | `7F` o `08` |

El problema: si llega `ESC`, ¿es la tecla Esc o el comienzo de una flecha?

```mermaid
flowchart TD
    R["read 1 byte (bloquea)"] --> A{"byte"}
    A -- "\\r \\n" --> EN[Enter]
    A -- "\\t" --> TB[Tab]
    A -- "127 / \\b" --> BS[Backspace]
    A -- otro --> CH["Char(c)"]
    A -- "27 (ESC)" --> T["cambia a VMIN=0, VTIME=1<br/>(espera máx. 100 ms)"]
    T --> R2["lee hasta 2 bytes más"]
    R2 --> RS["restaura termios"]
    RS --> Q{"¿llegaron 2 bytes y<br/>el 1º es '[' u 'O'?"}
    Q -- "sí: A/B/C/D" --> AR["Up / Down / Right / Left"]
    Q -- no --> ESC[Esc]
```

Cuando llega `ESC`, se cambia momentáneamente a un modo **con timeout** (`VTIME = 1` décima de segundo). Si en ese tiempo llegan `[` y una letra, es una flecha; si no, era Esc. También se acepta `ESC O A` (la forma que usan algunas terminales en modo aplicación).

`is_key(ev, K::Up, 'k')` permite que cada acción responda tanto a la flecha como a la tecla estilo vim.

### 4.4 `glyphs()`: cortar UTF-8 en columnas

```cpp
std::vector<std::string_view> glyphs(std::string_view s) {
    for (i = 0; i < s.size();) {
        auto c = (unsigned char)s[i];
        size_t n = c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4;
        n = min(n, s.size() - i);                   // por si el string viene truncado
        out.push_back(s.substr(i, n));
        i += n;
    }
}
int width_of(std::string_view s) { return glyphs(s).size(); }
```

El **primer byte** de un carácter UTF-8 indica cuántos bytes tiene:

```
0xxxxxxx           → 1 byte   (ASCII)          c < 0x80
110xxxxx 10xxxxxx  → 2 bytes  (á, ñ, é)         c < 0xE0
1110xxxx 10.. 10.. → 3 bytes  (─ │ ┌ … ▶ ✓)    c < 0xF0
11110xxx ...       → 4 bytes  (emoji)
```

Ejemplo: `"Raíz"` → `{"R", "a", "í", "z"}` → `width_of = 4` (aunque `size()` sea 5).

Devuelve `string_view`s que **apuntan al string original**, así que no copia nada. Cada glifo se trata como si ocupara 1 columna (ver limitaciones en la sección 6).

### 4.5 `Screen`: el framebuffer de texto

```cpp
class Screen {
public:
    Screen(int w, int h) : m_w(w), m_h(h), m_cells(w * h) {}
    void put(int x, int y, std::string_view g, std::string_view style);
    int  text(int x, int y, std::string_view s, std::string_view style, int max_w);
    void fill(Rect r, std::string_view style = color::none);
    void hline(int x, int y, int w, std::string_view g, std::string_view style);
    void panel(Rect r, std::string_view title, bool focused);
    void footer(Rect r, std::string_view s, std::string_view style);
    void flush(std::ostream& os) const;
private:
    struct Cell { std::string g = " "; std::string_view style; };
    int m_w, m_h;
    std::vector<Cell> m_cells;     // UN vector plano, fila por fila
};
```

#### Organización en memoria: arreglo plano *row-major*

A diferencia de `Canvas` (vector de vectores), `Screen` usa **un solo bloque contiguo** de `w * h` celdas. La celda `(x, y)` está en el índice `y * w + x`:

```
Pantalla lógica (w=5, h=3):              m_cells en memoria:

     x=0  1   2   3   4                  índice: 0  1  2  3  4 | 5  6  7  8  9 | 10 11 12 13 14
y=0  [ ][ ][ ][ ][ ]                            └── fila 0 ──┘ └── fila 1 ──┘ └─── fila 2 ───┘
y=1  [ ][ ][■][ ][ ]   ← (2,1)  →  1*5 + 2 = 7
y=2  [ ][ ][ ][ ][ ]
```

Cada `Cell` guarda:

- `g`: el glifo (1 a 4 bytes UTF-8)
- `style`: `string_view` a una constante de `color::` (no se copia)

#### Primitivas de dibujo

**`put(x, y, g, style)`**: la única función que escribe en `m_cells`. **Recorta**: si `(x, y)` está fuera de la pantalla, no hace nada. Todo lo demás se construye sobre ella, así que ninguna función de dibujo puede escribir fuera del arreglo.

**`text(x, y, s, style, max_w)`**: escribe un texto cortándolo a `max_w` columnas. Si no cabe, el último glifo visible se reemplaza por `…`. Devuelve las columnas usadas, y eso permite **encadenar** textos:

```cpp
int x = a.x + s.text(a.x, a.y, "Raíz: ", color::dim, a.w);     // devuelve 6
s.text(x, a.y, std::to_string(hash), color::accent, a.x + a.w - x);
```

```
max_w = 8,  s = "BinaryTree"  →  B i n a r y T …
                                 └─── 8 cols ───┘
```

**`fill(r, style)`**: rellena un rectángulo con espacios. Se usa para borrar lo que hay debajo de una ventana modal y para pintar el fondo de la fila seleccionada.

**`panel(r, title, focused)`**: dibuja un marco con título.

```
Sin foco (k_round, gris):          Con foco (k_heavy, verde):
╭─ Registro ──────────╮            ┏━ [2] Árboles ━━━━━━━┓
│                     │            ┃                     ┃
╰─────────────────────╯            ┗━━━━━━━━━━━━ 3 de 5 ━┛
```

`k_round` / `k_heavy` son arreglos de 6 glifos: `{esq_sup_izq, esq_sup_der, esq_inf_izq, esq_inf_der, horizontal, vertical}`. El panel activo usa **borde grueso además de otro color**, así que se distingue también con `NO_COLOR`.

Orden de dibujo: dos `hline` (arriba y abajo), los laterales con `put`, las 4 esquinas y el título encima del borde superior en `x + 2`.

**`footer(r, s, style)`**: texto alineado a la derecha **encima del borde inferior** (por ejemplo `3 de 5`, `Enter: entrar al panel`).

#### `put_clipped`: recorte contra un rectángulo arbitrario

```cpp
void put_clipped(Screen& s, Rect clip, int x, int y, std::string_view text, std::string_view style) {
    if (y < clip.y || y >= clip.y + clip.h) return;
    for (auto g : glyphs(text)) {
        if (x >= clip.x && x < clip.x + clip.w) s.put(x, y, g, style);
        ++x;
    }
}
```

`put` solo recorta contra los bordes de la pantalla. `put_clipped` recorta contra **el área interior de un panel**, de modo que un árbol grande desplazado no se salga de su marco. Glifo a glifo: lo que cae fuera se descarta, pero `x` sigue avanzando para mantener la alineación.

```
            clip
       ┌──────────────┐
  (20,4│) (40,5) (60,6│) (80,7)
       └──────────────┘
   ▲ descartado        ▲ descartado
```

### 4.6 `flush()`: de la memoria a la terminal en una escritura

```cpp
void flush(std::ostream& os) const {
    static const bool no_color = std::getenv("NO_COLOR") != nullptr;
    std::string out = "\033[H";                  // cursor a (1,1)
    std::string_view cur = "\x01";               // estilo "imposible", fuerza el primer cambio
    for (int y = 0; y < m_h; ++y) {
        for (int x = 0; x < m_w; ++x) {
            const auto& c = m_cells[y * m_w + x];
            auto st = c.style;
            if (no_color) st = (st == color::sel || st == color::cursor) ? "7" : color::none;
            if (st != cur) {                     // solo emite ANSI cuando CAMBIA el estilo
                out += "\033[0m";
                if (!st.empty()) out.append("\033[").append(st).append("m");
                cur = st;
            }
            out += c.g;
        }
        if (y + 1 < m_h) out += "\r\n";
    }
    out += "\033[0m";
    os << out << std::flush;                     // UNA sola escritura
}
```

Tres decisiones importantes:

1. **Todo se arma en un `std::string` y se escribe de una vez.** Si se escribiera celda por celda, la terminal podría mostrar el frame a medio dibujar (parpadeo). Con una sola escritura el frame aparece completo.

2. **Compresión de estilos tipo run-length.** Solo se emite `\033[0m\033[...m` cuando el estilo cambia respecto a la celda anterior. Una fila de 80 `─` del mismo color produce **un** código de color y 80 glifos, no 80 códigos.

   ```
   celdas:   [╭ frame][─ frame][─ frame][  none][R title][e title]...
   salida:   ESC[0mESC[38;5;240m╭── ESC[0m  ESC[0mESC[37mRe...
                  └ cambio ┘           └cambio┘ └─ cambio ─┘
   ```

   El valor inicial `"\x01"` no coincide con ningún estilo real, así que la primera celda siempre emite su estilo.

   Comparar `string_view` compara el **contenido**, así que dos constantes con el mismo código (por ejemplo `frame_on` y `title_on`, ambos `"1;32"`) no generan un cambio innecesario.

3. **`NO_COLOR`**: si la variable existe, se quita todo el color salvo la selección y el cursor de texto, que pasan a video inverso (`7`) para seguir siendo visibles.

No hace falta borrar la pantalla (`ESC[2J`): `Screen` cubre **todas** las celdas `w × h`, y cada frame sobrescribe el anterior entero partiendo de `ESC[H`. Se usa `\r\n` en lugar de `\n` para que el retorno de carro no dependa de la configuración de salida de la terminal.

### 4.7 El puente entre los dos archivos: `draw_tree`

Este es el punto donde se juntan `visualization.h` y la TUI:

```cpp
template <visual::TreeView V>
void draw_tree(Screen& s, Rect a, const V& view, int sx, int sy) {
    if (!view.valid(view.root())) return empty_hint(s, a);
    auto canvas = visual::detail::draw(view);                 // ← motor de visualization.h
    const auto& rows = canvas.rows();
    for (int r = 0; r < a.h && sy + r < rows.size(); ++r) {   // filas visibles a partir de sy
        const auto& row = rows[sy + r];
        for (size_t x = 0; x < row.size(); ++x)
            if (!row[x].text.empty() && !row[x].blank())      // salta continuaciones "" y espacios
                put_clipped(s, a, a.x + x - sx, a.y + r, row[x].text, row[x].style);
    }
}
```

```mermaid
flowchart LR
    TV["m_tree.tree_view()"] --> D["visual::detail::draw()"]
    D --> CV["Canvas<br/>(vector&lt;vector&lt;Cell&gt;&gt;)"]
    CV -->|"celda (x, sy+r)"| PC["put_clipped(a.x + x - sx, a.y + r)"]
    PC --> SC["Screen<br/>(vector&lt;Cell&gt; w*h)"]
```

Cómo se traduce cada celda del `Canvas`:

| Celda del Canvas | Qué hace `draw_tree` |
|---|---|
| `" "` (blank) | la salta, así no tapa el fondo |
| `""` (continuación) | la salta |
| `"─"`, `"┴"`... | `put_clipped` → 1 glifo → 1 celda de `Screen` |
| `"(50,1)"` (etiqueta completa) | `put_clipped` la **divide en glifos** y la coloca en 6 celdas consecutivas de `Screen` |

Es decir: en el `Canvas`, la etiqueta ocupa 1 celda con texto y 5 continuaciones; en el `Screen` se vuelve a repartir en 6 celdas de un glifo cada una. Las dos representaciones son equivalentes en columnas.

**Scroll**: `sx` y `sy` (`m_sx`, `m_sy` de la pestaña) desplazan la "ventana" sobre el lienzo. `sy` decide desde qué fila del Canvas empieza y `sx` se resta a la columna. Lo que queda fuera del área lo descarta `put_clipped`.

```
                Canvas completo (más grande que el panel)
     ┌──────────────────────────────────────────────────┐
     │              (50,1)                              │
     │    ┌───── sx ────▶┌─────────────────┐            │
     │    │         sy ▼ │ ventana visible │            │
     │    │              │   = Rect a      │            │
     │    │              └─────────────────┘            │
     └──────────────────────────────────────────────────┘
```

Los colores por nivel (`style::levels`) pasan **intactos**: `Cell::style` es un `string_view` a `"1;93"` y `Screen::flush` lo emite igual que cualquier `color::*`.

### 4.8 `draw_array` y `draw_chain`

La TUI **no reutiliza** `print_cells` / `print_chain` de `visualization.h`, porque esas funciones escriben directo a un stream y no se pueden recortar ni ajustar a un panel. Las reimplementa sobre `Screen`.

#### `draw_array`: celdas con salto de línea

```cpp
int cw = max(3, max_width_of_values + 2);              // ancho uniforme por celda
auto per_row = max(1, (a.w - 1) / (cw + 1));           // cuántas caben por fila
for (start = 0; start < items.size(); start += per_row, y += 5) { ... }
```

Cada "fila" de celdas ocupa **5 líneas** (tapa, valor, base, índice, vacía). Si los elementos no caben en el ancho del panel, sigue en la siguiente fila:

```
┌───────┬───────┬───────┐     ← y
│(10,1) │(20,2) │(30,3) │     ← y+1  (valor centrado en cw)
└───────┴───────┴───────┘     ← y+2
    0       1       2         ← y+3  (índice centrado)
                              ← y+4
┌───────┐                     ← y+5  (siguiente fila)
│(40,4) │
└───────┘
    3
```

#### `draw_chain`: flechas con *word wrap*

```cpp
constexpr std::string_view link = visual::DoubleLinkedView<C> ? " ⇄ " : " → ";
constexpr std::string_view tail = visual::CircularView<C> ? " ↺ vuelve al inicio" : " → ∅";
auto emit = [&](std::string_view t, std::string_view style) {
    int w = width_of(t);
    if (x + w > a.x + a.w && x > a.x) { x = a.x + 2; y += 2; }   // no cabe: salta de línea
    put_clipped(s, a, x, y, t, style);
    x += w;
};
```

Aquí se ve que **los concepts de `visualization.h` se reutilizan** aunque no se use su función de dibujo: `DoubleLinkedView` y `CircularView` deciden las flechas en tiempo de compilación.

```
cabeza →  [ (5,2) ] ⇄ [ (15,1) ] ⇄ [ (20,4) ]
  ⇄ [ (30,3) ] → ∅
```

`values_of(c)` convierte cada elemento a texto con `(*it).getValue()` (solo el valor, sin `ref`).

### 4.9 `ContainerTab` y las pestañas concretas

```cpp
class ContainerTab {
public:
    virtual std::string summary() const = 0;              // "4 elem", "7 nodos"
    virtual std::vector<Action> actions() const = 0;      // teclas disponibles
    virtual Msg  run(char key, const std::string& input) = 0;  // ejecuta una acción
    virtual void render(Screen& s, Rect area) const = 0;  // se dibuja en su área
    virtual bool navigate(const KeyEvent&) { return false; }   // flechas propias (Spreadsheet)
    virtual char enter_action() const { return 0; }            // acción de Enter
    virtual std::string initial_input(char) const { return ""; } // texto inicial del input
    void scroll(int dx, int dy);                          // m_sx, m_sy >= 0
protected:
    int m_sx = 0, m_sy = 0;
    Ref m_next_ref = 1;
};
```

```mermaid
classDiagram
    class ContainerTab {
        <<abstract>>
        +summary() string
        +actions() vector~Action~
        +run(key, input) Msg
        +render(Screen&, Rect)
        +navigate(KeyEvent) bool
        +enter_action() char
        +initial_input(char) string
        +scroll(dx, dy)
        #m_sx, m_sy
    }
    ContainerTab <|-- VectorTab : draw_array
    ContainerTab <|-- LinkedListTab~T~ : draw_chain
    ContainerTab <|-- HeapTab~T~ : draw_tree
    ContainerTab <|-- SearchTreeTab~T~ : draw_tree
    ContainerTab <|-- MerkleTab : texto + draw_tree
    ContainerTab <|-- HashTableTab : tabla clave/valor
    ContainerTab <|-- SpreadsheetTab : grilla + draw_tree(AST)
```

Hay dos niveles de polimorfismo:

- **Dinámico** (`virtual`): `App` guarda `unique_ptr<ContainerTab>` y llama `render` sin conocer el tipo.
- **Estático** (plantillas): `LinkedListTab<SortedLinkedList<int>>`, `LinkedListTab<SortedCircularLinkedList<int>>`... Una sola clase sirve para las 4 listas, y `draw_chain<C>` elige las flechas en compilación.

`render(Screen&, Rect)` recibe **solo su rectángulo**. Cada pestaña dibuja en coordenadas absolutas de pantalla, pero limitada a `a`.

#### Detalle de `render` en las pestañas no triviales

**`HashTableTab`**: calcula el ancho de la columna de claves (`kw`) y dibuja:

```
Clave │ Valor
──────┼──────
ana   │ 18
luis  │ 20
```

**`MerkleTab`**: escribe dos líneas de texto encadenando `s.text` (raíz y bloques) y después llama `draw_tree` en un `Rect` **reducido 3 filas**: `{a.x, a.y + 3, a.w, a.h - 3}`. Así se ve cómo un `Rect` se subdivide para componer.

**`SpreadsheetTab`**: el más complejo.

```
A1 = 10    fórmula: ...                       ← línea de estado (y = a.y)
                                              ← vacía
    │     A     │     B     │     C     │     ← grid.y   (encabezados)
────┼───────────┼───────────┼───────────┤     ← grid.y+1
   1│ 10        │ 5         │ 15        │     ← grid.y+2 ...
   2│ 20        │ 110       │ 11.66666… │
─ Árbol de la fórmula de B2 ──────────────    ← solo si m_show_ast y a.h >= 14
            +
         ┌──┴──┐
        A1     *
             ┌─┴─┐
            A2   B1
```

- Columnas de ancho fijo `cw = 11`; los números de fila ocupan `hw = 4`.
- `vis_cols` / `vis_rows` = cuántas caben.
- **El viewport sigue al cursor**: `c0 = max(1, m_col - vis_cols + 1)` y `r0` igual. Si el cursor sale por la derecha o por abajo, la grilla se desplaza para que siga visible.
- La celda actual se pinta con `fill(..., color::sel)` (fondo azul) y las celdas con error (`#...`) con `color::err`.
- `col_name(col)` convierte 1→A, 26→Z, 27→AA (base 26 "biyectiva", sin cero).
- El árbol de la fórmula (`f.tree_view()` del `ExprTree`) se dibuja con **el mismo `draw_tree`** que los BST: cualquier cosa que cumpla `TreeView` se puede mostrar.

### 4.10 `App`: diseño de pantalla, modos y bucle principal

#### Estado

```cpp
std::vector<Group> m_groups;      // [0] Listas, [1] Árboles, [2] Tablas
std::size_t m_group = 0;          // grupo activo
bool m_main_focus = false;        // foco: lista lateral (false) o panel principal (true)
Mode m_mode = Mode::Normal;       // Normal | Input | Help
char m_pending = 0;               // acción que espera la entrada de texto
std::string m_prompt, m_input;    // título y contenido del cuadro de entrada
std::deque<Msg> m_log;            // registro (máximo 200 mensajes)
bool m_quit = false;
```

#### Distribución de la pantalla (`draw`)

```cpp
int body_h = s.h() - 1;                              // la última fila es la barra de teclas
int side_w = std::clamp(s.w() * 3 / 10, 28, 40);    // 30 % del ancho, entre 28 y 40 columnas
int log_h  = body_h >= 28 ? 7 : 5;
```

```
 0                side_w                                          w
 ┌────────────────┬───────────────────────────────────────────────┐ 0
 │╭─[1] Listas───╮│┏━ BinaryTree · 7 nodos ━━━━━━━━━━━━━━━━━━━━━┓│
 ││   Vector  4 e││┃ Árbol binario de búsqueda: izq < nodo < der ┃│
 │╰──────── 1 de 5│┃ Cada nodo se muestra como (valor, ref).     ┃│
 │┏━[2] Árboles━━┓│┃                                             ┃│
 │┃   MinHeap    ┃│┃              (50,1)                         ┃│  draw_main
 │┃ ▶ BinaryTree ┃│┃          ┌──────┴──────┐                    ┃│  {side_w, 0,
 │┃   AVL        ┃│┃       (30,2)        (70,3)                  ┃│   w-side_w,
 │┗━━━━━━━ 3 de 5┛│┃                                             ┃│   body_h-log_h}
 │╭─[3] Tablas───╮│┗━━━━━━━━━━━━━━━━━━━━━━━ Esc: volver a lista ━┛│
 ││   HashTable  ││╭─ Registro ──────────────────────────────────╮│ body_h-log_h
 │╰──────────────╯││ ✓ BinaryTree › insert(45)                   ││  draw_log
 │╭─ Acciones ───╮││ ✗ BinaryTree › 99 no está en el árbol       ││
 ││  a  Insertar │││                                             ││
 │╰──────────────╯│╰─────────────────────────────────────────────╯│
 └────────────────┴───────────────────────────────────────────────┘ body_h
  elegir container: ↑↓ | cambiar grupo: ←→ | entrar al panel: Enter    ← draw_keybar (h-1)
  draw_sidebar {0, 0, side_w, body_h}
```

Orden de dibujo y superposición (*painter's algorithm*):

```cpp
draw_sidebar(...);
draw_main(...);
draw_log(...);
draw_keybar(...);
if (m_mode == Mode::Input) draw_input(s);   // encima de todo
if (m_mode == Mode::Help)  draw_help(s);    // encima de todo
```

Las ventanas modales se dibujan **al final**: primero `fill(r)` borra las celdas de su rectángulo y luego `panel` dibuja el marco. Como el `Screen` es una matriz, "estar encima" significa simplemente haber escrito después en esas celdas.

```
┌────────────────────────────────────────────┐
│ (todo lo de abajo ya está en m_cells)      │
│     ┏━ Valor a insertar (entero) ━━━━━━┓   │
│     ┃                                  ┃   │  ← fill() + panel(..., true)
│     ┃ › 45█                            ┃   │  ← "█" = put(" ", color::cursor) → video inverso
│     ┗━━━━ Enter: confirmar · Esc: ... ━┛   │
└────────────────────────────────────────────┘
```

En `draw_input`, si el texto es más largo que la caja, se muestran **los últimos** `room` glifos para que lo que escribes siempre esté visible.

#### `draw_sidebar`: paneles que se colapsan

```cpp
int need = actions.size() + 2;
for (g : m_groups) need += g.tabs.size() + 2;
bool collapse = need > r.h;
```

Si no caben todos los grupos expandidos más el panel de acciones, los grupos **inactivos** se reducen a 3 filas y muestran solo su elemento seleccionado. Cada fila muestra `▶ nombre` a la izquierda y el `summary()` a la derecha, si hay espacio.

#### `run()`: el bucle

```cpp
while (!m_quit) {
    auto [w, h] = terminal_size();
    Screen s(w, h);
    if (w < 60 || h < 18) { /* aviso "ventana muy pequeña" */ continue; }
    draw(s);
    s.flush(std::cout);
    on_key(read_key());
}
```

En cada iteración se crea un `Screen` **nuevo**, así que se empieza con todas las celdas en `" "` sin estilo, y no queda basura del frame anterior.

#### Ejecución de acciones

```mermaid
sequenceDiagram
    participant K as Tecla 'a'
    participant A as App
    participant T as SearchTreeTab
    participant L as m_log

    K->>A: on_key(Char 'a')
    A->>T: actions()
    T-->>A: {'a', "Insertar", "Valor a insertar"}
    A->>A: start_action → prompt no vacío<br/>m_mode = Input, m_pending='a'
    Note over A: siguiente frame dibuja draw_input
    K->>A: '4', '5' → m_input = "45"
    K->>A: Enter
    A->>A: m_mode = Normal
    A->>T: run('a', "45")  (dentro de try)
    T->>T: parse_int → insert(45)
    T-->>A: Msg{"insert(45)", ok}
    A->>L: "BinaryTree › insert(45)"
    Note over A: siguiente frame: árbol nuevo + log
```

`execute()` envuelve `run()` en `try/catch`: una excepción del contenedor (por ejemplo, una fórmula inválida) aparece como `✗` en el registro en lugar de terminar el programa.

### 4.11 Manejo de teclado (`on_key`)

Es una máquina de estados con prioridad por modo:

```mermaid
stateDiagram-v2
    [*] --> Lista
    Lista --> Panel : Enter / 0 / Tab
    Panel --> Lista : Esc / Tab / 1-3
    Lista --> Lista : ↑↓ elegir · ←→ grupo · 1-3 saltar
    Panel --> Panel : ←↑↓→ scroll o navigate()
    Lista --> Input : tecla de acción con prompt
    Panel --> Input : tecla de acción con prompt / Enter (enter_action)
    Input --> Lista : Esc (cancela) / Enter (execute)
    Lista --> Help : ?
    Panel --> Help : ?
    Help --> Lista : Esc / Enter / ? / q
    Lista --> [*] : q / Ctrl+C
    Panel --> [*] : q / Ctrl+C
```

(Al salir de `Input` o `Help` se conserva `m_main_focus`, así que se vuelve a Lista o a Panel según dónde estabas.)

Detalles:

- **Input**: `Backspace` borra **un carácter UTF-8 completo**. Primero quita los bytes de continuación (`10xxxxxx`, es decir `(b & 0xC0) == 0x80`) y después el byte inicial. Solo se aceptan bytes `>= 32` (sin caracteres de control).
- **Panel**: primero se le da a la pestaña la oportunidad de usar la tecla (`navigate`, que en `Spreadsheet` mueve la celda). Si no la usa, se hace scroll: ±4 columnas en horizontal y ±2 filas en vertical (2 = la altura de un nivel del árbol).
- **Lista**: `move_selection` pasa al grupo siguiente o anterior al llegar al final o al inicio del grupo actual.

---

## 5. Comparación `Canvas` frente a `Screen`

| | `visual::detail::Canvas` | `Screen` (TUI) |
|---|---|---|
| Estructura | `vector<vector<Cell>>` (filas de longitud variable) | `vector<Cell>` plano, `y*w + x` |
| Tamaño | crece al escribir (`row_at`) | fijo `w × h` desde el constructor |
| Fuera de rango | amplía | descarta (`put` recorta) |
| Celda | `{text, style}`; la etiqueta completa va en una celda + continuaciones `""` | `{g, style}`; siempre 1 glifo por celda |
| Vacío | `" "` = blank | `" "` |
| Impresión | por fila, recorta espacios finales, 1 par ANSI por celda con estilo | 1 string completo, ANSI solo al cambiar de estilo, sin recorte |
| Color | `Painter` (decide si hay TTY o `NO_COLOR`) | siempre, salvo `NO_COLOR` |
| Uso | dibujo único en un stream | framebuffer redibujado en cada tecla |

```mermaid
flowchart LR
    subgraph V["visualization.h"]
        L[layout] --> P[paint_box] --> CV[(Canvas)]
        CV --> PR["print / print_at_cursor"]
    end
    subgraph T["Tui.cpp"]
        CV -->|draw_tree| SC[(Screen)]
        DA[draw_array] --> SC
        DC[draw_chain] --> SC
        PN["panel / text / fill"] --> SC
        SC --> FL[flush]
    end
    PR --> O1[std::ostream]
    FL --> O2[std::cout<br/>pantalla alternativa]
```

---

## 6. Limitaciones conocidas

1. **Ancho de caracteres "anchos"**: `glyphs()` asume 1 glifo = 1 columna. Los emoji y los caracteres CJK ocupan 2 columnas en la mayoría de terminales, así que desalinearían la TUI. Para corregirlo haría falta `wcwidth()`.
2. **`Canvas::label` mide en bytes**: usa `text.size()`, no `width_of`. Si una etiqueta de nodo tuviera caracteres no ASCII (`"ñ"`), el `Canvas` reservaría más columnas que las que realmente ocupa y el dibujo vertical quedaría corrido. Con los `(valor,ref)` numéricos actuales no pasa.
3. **Redibujo completo**: en cada tecla se vuelve a ejecutar `visual::detail::draw()` (layout completo del árbol) y se emite toda la pantalla. Es O(n) por tecla; con los tamaños de la TUI no se nota.
4. **`print_table` sin color y con ancho común**: una celda larga ensancha todas las columnas.
5. **`Layout::Cursor`** depende de `ESC[s` / `ESC[u` (guardar y restaurar el cursor), que casi todas las terminales modernas soportan, pero no todas.
6. **Sin soporte de ratón**, y las teclas especiales distintas de las flechas (Inicio, Fin, F1...) llegan como `Esc` seguido de caracteres sueltos.

---

## 7. Resumen de secuencias ANSI usadas

| Secuencia | Dónde | Efecto |
|---|---|---|
| `ESC[<código>m` | `Painter`, `Screen::flush` | aplicar estilo / color |
| `ESC[0m` | ambos | quitar estilos |
| `ESC[H` | `Screen::flush` | cursor a la esquina superior izquierda |
| `ESC[nA` / `ESC[nB` | `print_cursor` | subir / bajar n filas |
| `ESC[nC` | `print_at_cursor` | avanzar n columnas sin escribir |
| `ESC[s` / `ESC[u` | `print_cursor` | guardar / restaurar la posición del cursor |
| `ESC[?1049h` / `ESC[?1049l` | `TerminalGuard` | entrar / salir de la pantalla alternativa |
| `ESC[?25l` / `ESC[?25h` | `TerminalGuard` | ocultar / mostrar el cursor |

Llamadas al sistema (POSIX):

| Llamada | Dónde | Para qué |
|---|---|---|
| `isatty(fd)` | `Painter`, `terminal_width`, `RunTUI` | ¿es una terminal real? |
| `ioctl(fd, TIOCGWINSZ, &ws)` | `terminal_width`, `terminal_size` | columnas y filas de la ventana |
| `tcgetattr` / `tcsetattr` | `TerminalGuard`, `read_key` | modo raw y timeout para Esc |
| `sigaction(SIGWINCH)` | `TerminalGuard` | despertar `read()` al cambiar el tamaño |
| `read(STDIN_FILENO, &c, 1)` | `read_key` | leer un byte de teclado |
| `getenv("NO_COLOR")` | `Painter`, `Screen::flush` | respetar la convención de no usar color |
