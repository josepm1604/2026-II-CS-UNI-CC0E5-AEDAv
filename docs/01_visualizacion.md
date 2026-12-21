# Visualización genérica (`containers/core/visualization.h`)

Este documento explica cómo se dibujan los contenedores en la terminal: árboles (`BinaryTree`, `AVLTree`, `Heap`, `HashTable`) y estructuras lineales (`Vector`, las listas). También explica dónde se usa ese código en el resto del proyecto.

---

## 1. La idea en una frase

`visualization.h` **no conoce ningún contenedor**. Solo sabe dibujar "algo" que responda a unas pocas preguntas: *¿cuál es la raíz?*, *¿cuál es su hijo izquierdo/derecho?*, *¿existe este nodo?*, *¿cómo lo escribo?*. Cada contenedor responde esas preguntas con un objeto adaptador llamado **vista** (`View`).

```mermaid
flowchart LR
    subgraph Contenedores
        BT["BinaryTree / AVLTree / HashTable<br/>View con punteros"]
        H["Heap<br/>View con índices"]
        V["Vector"]
        L["LinkedList (simple, doble, circular)"]
    end
    subgraph "visualization.h"
        TV{{"concept TreeView"}}
        LV{{"concept LinearView"}}
        ALG["print_tree (Vertical · Sideways · Cursor) · print_linear"]
    end
    VO["mixin VisualOp (traversalops.h)"]

    BT -- tree_view() --> TV
    H -- tree_view() --> TV
    V --> LV
    L --> LV
    TV --> ALG
    LV --> ALG
    VO -- llama a --> ALG
```

El sistema tiene tres capas:

| Capa | Archivo | Responsabilidad |
|---|---|---|
| 1. Adaptadores | `binarytree.h`, `Heap.h` | Cada contenedor expone un `tree_view()` |
| 2. Algoritmos | `visualization.h` | Dibujan cualquier cosa que cumpla los *concepts* |
| 3. Métodos | `traversalops.h` (`VisualOp`) | Convierten los algoritmos en métodos del contenedor (`t.print_tree(cout)`, `t.print_tree(cout, visual::Layout::Sideways)`) |

---

## 2. Los *concepts* (el contrato)

### 2.1 `TreeView`: qué debe tener una vista de árbol

```cpp
template <class V>
concept TreeView = requires(const V& v, typename V::Handle h, std::ostream& os) {
    { v.root() } -> std::same_as<typename V::Handle>;
    { v.child(h, true) } -> std::same_as<typename V::Handle>;
    { v.valid(h) } -> std::convertible_to<bool>;
    v.label(os, h);
};
```

| Requisito | Significado |
|---|---|
| `typename V::Handle` | El tipo que identifica a un nodo. Puede ser un puntero, un índice o lo que sea. |
| `root()` | Devuelve el handle de la raíz. |
| `child(h, side)` | Devuelve el hijo izquierdo (`false`) o derecho (`true`). |
| `valid(h)` | Indica si el handle apunta a un nodo que existe. |
| `label(os, h)` | Escribe el texto del nodo en el stream. |

Una vista puede tener además `height(h)`, pero ningún layout lo usa: la altura del dibujo sale del `Canvas` (ver §4.3).

**¿Por qué `Handle` y no `Node*`?** Porque el `Heap` es un árbol *implícito*: no tiene punteros, sus nodos son posiciones de un arreglo. Si el concept exigiera punteros, el Heap no se podría dibujar. Con un `Handle` abstracto, el árbol de punteros usa `const Node*` y el Heap usa `size_t`.

### 2.2 `HasTreeView`: el contenedor sabe dar una vista

```cpp
template <class C>
concept HasTreeView = requires(const C& c) {
    { c.tree_view() } -> TreeView;
};
```

Lo cumple cualquier contenedor con un método `tree_view()` cuyo resultado cumpla `TreeView`. La sintaxis `-> TreeView` significa "el tipo que devuelve debe satisfacer el concept".

### 2.3 Concepts lineales

```cpp
template <class C>
concept LinearView = requires(const C& c, std::ostream& os) {
    c.begin();
    c.end();
    os << *c.begin();
};

template <class C>
concept LinkedView = LinearView<C> && requires(const typename C::Node& node) { node.m_pNext; };

template <class C>
concept DoubleLinkedView = LinkedView<C> && requires(const typename C::Node& node) { node.m_pPrev; };

template <class C>
concept CircularView = LinkedView<C> && C::is_circular;
```

Forman una **jerarquía**: cada uno *refina* al anterior con `&&`.

```
LinearView          (se puede recorrer e imprimir: Vector, Heap, listas)
 └── LinkedView     (+ sus nodos tienen m_pNext: listas)
      ├── DoubleLinkedView  (+ m_pPrev: listas dobles)
      └── CircularView      (+ C::is_circular == true)
```

La detección se hace **por estructura**, no por nombre. No hay ningún `if (es LinkedList)`: si el nodo tiene un miembro `m_pNext`, es una lista. `CircularView` usa la constante `static constexpr bool is_circular` que define `LinkedList` (`linkedlist.h:18`).

---

## 3. Los adaptadores: `tree_view()` en cada contenedor

### 3.1 `BinaryTree::View` (punteros)

```cpp
struct View {
    using Handle = const Node*;
    const BinaryTree* tree;

    Handle root() const { return tree->m_root; }
    Handle child(Handle node, bool side) const { return node->m_pChild[side]; }
    bool valid(Handle node) const { return node != nullptr; }
    void label(std::ostream& os, Handle node) const { tree->print_node(os, *node); }
    std::size_t height(Handle node) const { return tree->height(node); }
};

View tree_view() const { return View{this}; }
```

- Es una **struct anidada**. En C++, una clase anidada es un miembro de la clase que la contiene y puede acceder a sus miembros `private` y `protected`. Por eso puede leer `m_root` (privado) y llamar a `print_node` y `height(const Node*)` (protegidos) sin que tengan que ser públicos.
- Solo guarda un puntero al árbol. **No copia nada** ni es dueña de nada, así que solo es válida mientras el árbol exista.
- `child(h, side)` encaja directamente con el arreglo `m_pChild[2]`: `false` → 0 → izquierdo, `true` → 1 → derecho.
- `label` delega en `print_node`, que es **virtual**. En `BinaryTree` imprime `(50,500)`; `AVLTree` lo sobrescribe para imprimir `(50,500)[0]` con el factor de balance. Como `tree` apunta al objeto real, se ejecuta la versión del AVL. **Un solo `View` sirve para los dos árboles.**
- `height` delega en otro virtual. El AVL lo implementa en O(log n) usando los balances.
- `View{this}` es *inicialización de agregado*: `View` no tiene constructores y tiene un solo miembro, así que `this` va a `tree`.

### 3.2 `Heap::View` (índices)

```cpp
struct View {
    using Handle = size_t;
    const Storage* data;

    Handle root() const { return 0; }
    Handle child(Handle i, bool side) const { return 2 * i + 1 + side; }
    bool valid(Handle i) const { return i < data->size(); }
    void label(std::ostream& os, Handle i) const { os << (*data)[i]; }
};
```

Es la fórmula clásica del heap en arreglo: los hijos de `i` están en `2i+1` y `2i+2`. Como `side` es `bool`, `2*i + 1 + side` da las dos posiciones con una sola expresión. "No existe" significa que el índice se salió del arreglo.

**Esta es la ventaja del diseño:** los mismos algoritmos de dibujo funcionan sobre punteros y sobre índices sin cambiar una línea.

### 3.3 `HashTable`

No define un `View`. Contiene un `AVLTree` y su `print_tree` delega en él, que usa el `View` de `BinaryTreeBase` (compartido con `BinaryTree`, `AVLTree` y `MerkleTree`), en sus tres estilos. Las etiquetas salen como `(ana,21)[0]`. Ver `03_hashtable.md`.

---

## 4. Los algoritmos (`namespace visual::detail`)

Todos reciben la vista `v` y un handle `h`, y solo usan `v.root()`, `v.child()`, `v.valid()` y `v.label()`.

### 4.0 El punto de entrada: `print_tree` con un `Layout`

Hay **una sola** función pública para dibujar árboles. El estilo se elige con un `enum`:

```cpp
enum class Layout { Vertical, Sideways, Cursor };

template <TreeView V> void print_tree(std::ostream& os, const V& v, Layout layout = Layout::Vertical) {
    if (!v.valid(v.root())) return;
    switch (layout) {
    case Layout::Vertical: detail::print_vertical(os, v); break;
    case Layout::Sideways: detail::print_sideways(os, v); break;
    case Layout::Cursor: detail::print_cursor(os, v); break;
    }
}
```

- El árbol vacío se descarta **una vez**, aquí, y no en cada algoritmo.
- Los tres algoritmos (`print_vertical`, `print_sideways`, `print_cursor`) quedan en `visual::detail`: son detalles de implementación. Desde fuera solo se ve `print_tree(os, v, layout)`.

### 4.0.1 Colores: `Painter`

Los dibujos usan colores ANSI, pero **solo cuando tiene sentido**:

```cpp
enum class ColorMode { Auto, Always, Never };
inline ColorMode color_mode = ColorMode::Auto;

class Painter {
public:
    explicit Painter(const std::ostream& os) : m_on(enabled(os)) {}
    std::string operator()(std::string_view code, std::string_view text) const;  // "\033[<code>m" + text + "\033[0m"
    std::string level(std::size_t depth, std::string_view text) const;          // color según la profundidad
private:
    static bool enabled(const std::ostream& os);
    bool m_on;
};
```

- `enabled` decide una sola vez, al crear el `Painter`: si `color_mode` es `Always` o `Never`, manda eso; en modo `Auto`, no colorea si existe la variable de entorno `NO_COLOR`, y solo colorea si `os` es `std::cout`/`std::cerr` **y** está conectado a una terminal (`isatty`). Así, al escribir en un archivo o en un `ostringstream`, no se cuelan códigos de escape.
- Los códigos están en `visual::style` (`edge`, `value`, `index`, `head`, `end`, `loop`) y `style::levels` es una paleta que se repite por niveles: cada profundidad del árbol tiene su color.
- `Demos.cpp` reutiliza el mismo `Painter` en su `PrintColor`.

### 4.1 Utilidades

| Función | Qué hace |
|---|---|
| `repeat(s, n)` | Repite un string `n` veces. Se usa para `"─"`, que es un carácter UTF-8 de 3 bytes, por eso no sirve `std::string(n, c)`. |
| `to_text(value)` | Convierte cualquier cosa imprimible a `std::string` usando un `ostringstream`. |
| `label(v, h)` | Igual, pero con la etiqueta de un nodo: hace falta su longitud para centrar. |

### 4.2 `Layout::Sideways` (`print_sideways`): el árbol acostado

```
      ┌──── (80,800)
┌──── (70,700)
│     │     ┌──── (65,650)
│     └──── (60,600)
(50,500)
│     ┌──── (40,400)
│     │     └──── (35,350)
└──── (30,300)
      └──── (20,200)
```

```cpp
template <TreeView V>
void sideways(std::ostream& os, const Painter& paint, const V& v, typename V::Handle h, const std::string& prefix,
              int dir, std::size_t depth) {
    if (!v.valid(h)) return;
    sideways(os, paint, v, v.child(h, true), prefix + (dir < 0 ? "" : dir == 0 ? "│     " : "      "), 1, depth + 1);
    os << paint(style::edge, prefix + (dir < 0 ? "" : dir ? "┌──── " : "└──── "));
    os << paint.level(depth, label(v, h)) << '\n';
    sideways(os, paint, v, v.child(h, false), prefix + (dir < 0 ? "" : dir == 1 ? "│     " : "      "), 0, depth + 1);
}

template <TreeView V> void print_sideways(std::ostream& os, const V& v) {
    sideways(os, Painter(os), v, v.root(), "", -1, 0);
}
```

- `paint` y `depth` solo sirven para el color: las líneas con `style::edge` y cada etiqueta con el color de su nivel (`paint.level(depth, ...)`). Sin colores, el dibujo es idéntico.
- Es un **inorden invertido**: derecha → nodo → izquierda. Como se imprime de arriba hacia abajo, el subárbol derecho queda arriba y el izquierdo abajo. Girando la cabeza a la izquierda se ve el árbol normal.
- `dir` indica qué es este nodo respecto de su padre: `-1` es la raíz, `1` es un hijo derecho y `0` un hijo izquierdo. Los hijos de la raíz reciben prefijo vacío, por eso la raíz queda pegada al margen.
- `prefix` acumula lo que va antes de cada línea. Lleva una barra vertical `│` cuando hay que "conectar" con algo que está más abajo o más arriba:
  - Al bajar al hijo **derecho** de un nodo que es hijo **izquierdo** (`dir == 0`), se agrega `│`, porque la línea tiene que llegar hasta su padre, que está arriba.
  - Al bajar al hijo **izquierdo** de un nodo que es hijo **derecho** (`dir == 1`), también se agrega `│`, por la razón simétrica.
  - En los otros casos se agregan espacios.

### 4.3 `Canvas` y `draw`: un solo algoritmo de posicionamiento

`Vertical` y `Cursor` comparten el mismo dibujo. Primero se pinta el árbol en un `Canvas` (una grilla que crece sola) y después cada layout decide **cómo sacarla**.

```
                                                 (50,500)
                 ┌────────────────────────────────────┴────────────────────────────────────┐
            (30,300)                                                              (70,700)
     ┌───────────┴────────────────────────┐                       ┌────────────────────────┴───────────┐
(20,200)                         (40,400)             (60,600)                          (80,800)
                             ┌────────────┘                       └───────────┐
                        (35,350)                                      (65,650)
```

```cpp
class Canvas {
    struct Cell { std::string text = " "; std::string_view style; };
    void label(x, y, text, style);            // etiqueta: ocupa text.size() columnas
    void glyph(x, y, g, style);               // un carácter: ─ ┌ ┐ ┴ ┘ └
    void hline(from, to, y, g, style);
    void print(os, paint) const;              // Vertical
    void print_at_cursor(os, paint) const;    // Cursor
};
```

Las celdas son `std::string` y no `char` porque `─`, `┌` y `┴` ocupan varios bytes en UTF-8 pero una sola columna. Por eso `label` guarda el texto **entero en su primera celda** y deja las demás como `""`. El `Canvas` guarda el *estilo* de cada celda y recién al imprimir se aplica el `Painter`; así los códigos de color no se mezclan con las posiciones.

`draw(canvas, v, h, depth, col)` recorre el árbol **en inorden** con un contador `col` que solo crece, así cada nodo tiene su propia columna y nada se solapa:

1. dibuja el hijo izquierdo (devuelve su columna central, o `Absent`);
2. pone la etiqueta del nodo en `(col, 2·profundidad)` y avanza `col`;
3. dibuja el hijo derecho;
4. traza la línea de conexión en la fila de abajo con `hline` y `glyph`, y devuelve su propio centro para que lo use el padre.

Antes (versión con `Block`/`layout`) cada subárbol era un bloque que se pegaba al vecino con un desplazamiento, lo que compactaba más el dibujo pero exigía ~50 líneas. Ahora el árbol sale algo más ancho (los subárboles no se acercan entre sí) a cambio de un único algoritmo.

`print` imprime cada fila **sin los espacios del final**.

### 4.4 `Layout::Cursor` (`print_cursor`): la misma grilla con el cursor de la terminal

Dibuja el mismo `Canvas`, pero escribe en pantalla moviendo el cursor con **secuencias de escape ANSI**:

| Secuencia | Efecto |
|---|---|
| `\033[s` | guarda la posición del cursor |
| `\033[u` | vuelve a la posición guardada |
| `\033[nB` | baja `n` líneas |
| `\033[nC` | avanza `n` columnas |
| `\033[nA` | sube `n` líneas |

```cpp
template <TreeView V> void print_cursor(std::ostream& os, const V& v) {
    auto canvas = draw(v);
    auto rows = canvas.height();
    os << std::string(rows, '\n') << "\033[" << rows << 'A' << "\033[s";
    canvas.print_at_cursor(os, Painter(os));
    os << "\033[u\033[" << rows << 'B' << '\r' << std::flush;
}
```

(No comprueba si el árbol está vacío: eso ya lo hizo `print_tree`.)

1. Reserva `canvas.height()` líneas (una por nivel y una de conexión entre niveles) con saltos de línea, sube y guarda esa posición como "origen".
2. `print_at_cursor` va fila por fila: vuelve al origen (`\033[u`), baja `y`, avanza hasta la primera celda con tinta y escribe la fila.
3. Por último, coloca el cursor debajo del dibujo.

Ya no hace falta pedirle la altura a la vista antes de dibujar: sale del propio `Canvas`, así que el `height` opcional de la vista dejó de usarse.

**Limitación:** solo se ve bien en una terminal real. Las secuencias de movimiento del cursor se escriben siempre (no dependen del `Painter`), así que si se redirige a un archivo, quedan como texto.

### 4.5 Vista lineal: `print_linear`

```cpp
template <LinearView C> void print_linear(std::ostream& os, const C& c) {
    if constexpr (LinkedView<C>)
        detail::print_chain(os, c);
    else
        detail::print_cells(os, c);
}
```

- **Listas** (`print_chain`):
  ```
  head -> (1,10) -> (2,20) -> null              lista simple
  head <-> (1,10) <-> (2,20) <-> null           lista doble
  head -> (1,10) -> (2,20) -> (vuelve a head)   circular
  ```
  La flecha se elige con `DoubleLinkedView<C> ? " <-> " : " -> "`. Un concept usado como expresión es un `bool` constante, así que se puede usar en un ternario. El final se elige con `if constexpr (CircularView<C>)`.
- **Arreglos** (`print_cells`):
  ```
  ┌────────┬────────┬────────┐
  │ (1,10) │ (2,20) │ (4,40) │
  └────────┴────────┴────────┘
       0        1        2
  ```
  Convierte cada elemento a texto, calcula el ancho de cada celda y arma 4 líneas: borde superior, contenido, borde inferior e índices centrados.

---

## 5. La capa de métodos: `VisualOp` (`traversalops.h`)

Los algoritmos de `visual::` son funciones libres. Para poder escribir `arbol.print_tree(std::cout)` existe el **mixin** `VisualOp`:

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
        requires visual::HasTreeView<Self> || visual::LinearView<Self>
    void visualize(this const Self& self, std::ostream& os) {
        if constexpr (visual::HasTreeView<Self>)
            self.print_tree(os);
        else
            self.print_linear(os);
    }
};
```

Hay tres ideas de C++ moderno:

1. **Deducing this (C++23):** `this const Self& self` hace que `Self` sea el **tipo real** del objeto (`AVLTree<...>`, `Heap<...>`), no `VisualOp`. Sin eso, `VisualOp` no podría llamar a `tree_view()`, porque no sabe en qué clase está mezclado. Es lo mismo que se lograba antes con CRTP, pero sin tener que pasar el tipo como parámetro de plantilla.
2. **`requires` en cada método:** `print_tree` solo existe para los contenedores con `tree_view()`. En un `Vector`, `v.print_tree(cout)` no compila, con un error claro de concept no satisfecho.
3. **Bloqueo del mutex:** `LockedTraversal::guard(self)` toma el `m_mutex` del contenedor (que viene de `LockableOp`) mientras se dibuja. Así otro hilo no puede modificar el árbol a mitad del dibujo.

`visualize` es el punto de entrada genérico: si hay vista de árbol, dibuja el árbol (en estilo vertical); si no, dibuja la vista lineal.

Para los otros estilos se pasa el `Layout`:

```cpp
arbol.print_tree(std::cout);                              // vertical
arbol.print_tree(std::cout, visual::Layout::Sideways);    // acostado
arbol.print_tree(std::cout, visual::Layout::Cursor);      // con el cursor de la terminal
```

### Quién hereda `VisualOp`

Todos los paquetes de mixins de `traversalops.h` lo incluyen:

```cpp
using ForwardTraversalOps       = TraversalOps<CallOp, FirstThatOp, ApplyFunctionOp,
                                               PrintableOp, ReadableOp, VisualOp>;
using FullTraversalOps          = TraversalOps<CallOp, RCallOp, FirstThatOp, RFirstThatOp,
                                               ApplyFunctionOp, PrintableOp, ReadableOp, VisualOp>;
using ForwardSearchTraversalOps = TraversalOps<CallOp, FirstThatOp, PrintableOp,
                                               ReadableOp, VisualOp>;
using SearchTraversalOps        = TraversalOps<CallOp, RCallOp, FirstThatOp, RFirstThatOp,
                                               PrintableOp, ReadableOp, VisualOp>;
```

| Contenedor | Hereda (por defecto) | Métodos visuales disponibles |
|---|---|---|
| `Vector`, `LinkedList` (todas) | `FullTraversalOps` | `print_linear`, `visualize` |
| `Heap` | `SearchTraversalOps` | `print_tree` (3 estilos), `print_linear`, `visualize` |
| `BinaryTree`, `AVLTree`, `HashTable` | `SearchTraversalOps` | `print_tree` (3 estilos), `print_linear`, `visualize` |

El Heap tiene **las dos vistas**: se puede dibujar como árbol o como arreglo, porque cumple `HasTreeView` y también `LinearView`.

---

## 6. Dónde se usa en el proyecto

### Recorrido de una llamada

```
arbol.print_tree(std::cout)
  └── VisualOp::print_tree<AVLTree<...>>             (bloquea m_mutex)
        └── visual::print_tree(cout, arbol.tree_view(), Layout::Vertical)
              └── detail::print_vertical(os, v)
                    └── detail::draw(v) → Canvas   (recursivo, usa child/valid/label)
                          └── v.label(os, h) → tree->print_node(os, *h)   (virtual → AVL: "(v,ref)[bal]")
```

### En `Demos.cpp`

| Lugar | Uso |
|---|---|
| `concept TreeLike` | Exige, entre otras cosas, que se pueda llamar a `t.print_tree(os, visual::Layout::Sideways)`. |
| `concept Circular` | Es directamente `visual::CircularView<C>`. |
| `PrintColor` | Imprime con `visual::Painter`, así que respeta `NO_COLOR` y no colorea si la salida no es una terminal. |
| `TestVisualize` | Llama a `container.visualize(cout)` para **todos** los contenedores. Si el contenedor tiene vista de árbol pero no es `TreeLike` (es decir, un Heap), además lo imprime "como arreglo" con `print_linear`. |
| `TestTree` | Dibuja el árbol de ejemplo con los tres estilos. |
| `TestTreeRemove` | Lo dibuja con `Layout::Sideways` después de borrar nodos. |
| `TestTreeHeight` | Inserta 1..15 en orden y lo dibuja con los tres estilos. En el BST sale una "escalera" de altura 15; en el AVL, un árbol balanceado de altura 4. |
| `DemoHashTable` | Usa `edades.print_tree(cout)`. |
| `DemoAVLStepByStep`, `DemoHashTableStepByStep` | Usan la clase auxiliar `Unbalanced`, que sobrescribe `print_node` para mostrar la clave, el factor de balance con signo (`20[+1]`) y marcar con `<...>` el nodo desbalanceado. El dibujo sale del mismo `print_tree`. Ver `04_demos_concepts.md`. |

---

## 7. Cómo hacer dibujable un contenedor nuevo

- **Como árbol:** dale un `tree_view()` que devuelva una struct con `Handle`, `root`, `child`, `valid` y `label`. Si además hereda de cualquiera de los paquetes de `traversalops.h` (todos incluyen `VisualOp`), obtiene `print_tree` con sus tres estilos y `visualize` sin escribir nada más.
- **Como lineal:** basta con que tenga `begin()`/`end()` y que sus elementos se puedan imprimir. Si sus nodos tienen `m_pNext`, se dibuja como lista automáticamente.

No hace falta tocar `visualization.h`: ese es el objetivo del diseño.
