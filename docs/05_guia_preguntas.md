# Guía rápida para preguntas: iteradores, remove y visualización

Resumen de **dónde está cada cosa** y **cómo explicarla**. Los números de línea corresponden a la rama `AVL-HashTable`.

---

## Índice

1. [Los 6 iteradores del árbol](#1-los-6-iteradores-del-árbol)
2. [El `remove` del BinaryTree](#2-el-remove-del-binarytree)
3. [El `remove` en el AVL (`after_remove`, `replacement`, `take_place`)](#3-el-remove-en-el-avl)
4. [`using Parent::side_of` y el two-phase lookup](#4-using-parentside_of)
5. [La visualización del árbol](#5-la-visualización-del-árbol)
6. [Los colores: `namespace style` y `Painter`](#6-los-colores-namespace-style-y-painter)
7. [Respuestas cortas](#7-respuestas-cortas)

---

## 1. Los 6 iteradores del árbol

> **Respuesta corta:** "Hay una sola clase template, `BinaryTreeIterator<Node, Order, Reverse>`, en `containers/trees/binarytreeiterator.h`. Se instancia 6 veces (3 órdenes × normal/reverso). Los métodos `InOrder()`, `PreOrder()`, etc. están en `containers/trees/binarytree.h` y se prueban en `TestTreeTraversals` de `Demos.cpp`."

### 1.1 Implementación: `containers/trees/binarytreeiterator.h`

| Línea | Qué es | Para qué sirve |
|---|---|---|
| 6 | `enum class TreeOrder { PreOrder, InOrder, PostOrder }` | Los 3 órdenes |
| 9 | `extreme(cur, side)` | Baja siempre hacia un lado (mínimo o máximo de un subárbol) |
| 15–31 | `TraversalBase<Reverse>` | Define `L` y `R`. Con `Reverse = true` los intercambia y recorre **en espejo** |
| 36–56 | `TraversalPolicy<InOrder, Reverse>` | `first` = extremo izquierdo; `next` = sucesor |
| 58–78 | `TraversalPolicy<PreOrder, Reverse>` | `first` = raíz; `next` = primer hijo, o sube hasta encontrar un hermano derecho |
| 80–96 | `TraversalPolicy<PostOrder, Reverse>` | `first` = hoja más profunda; `next` = sube al padre o baja al subárbol derecho |
| 98–114 | `BinaryTreeIterator<Node, Order, Reverse>` | El iterador: el constructor llama a `Policy::first` y `operator++` llama a `Policy::next` |
| 116–124 | `TreeTraversal<Iterator>` | Objeto con `begin()`/`end()` para escribir `for (auto& n : tree.PreOrder())` |

**Idea clave:** el iterador sube por `m_pParent`, así que **no usa pila ni recursión**. Ocupa O(1) de memoria y cada `++` cuesta O(1) amortizado.

**Por qué no hay 6 algoritmos:** con `L`/`R` como constantes de compilación, el mismo código recorre el árbol normal o en espejo. Hay 3 políticas × 2 direcciones = 6 iteradores.

### 1.2 Dónde se exponen: `containers/trees/binarytree.h`

- **Línea 38:** alias `Traversal<Order, Reverse> = TreeTraversal<BinaryTreeIterator<const Node, Order, Reverse>>`.
- **Línea 89:** `traversal<Order, Reverse>()` crea el recorrido desde `m_root`.
- **Líneas 248–253:** los 6 métodos públicos.

| Método | Instancia |
|---|---|
| `InOrder()` | `<InOrder, false>` |
| `ReverseInOrder()` | `<InOrder, true>` |
| `PreOrder()` | `<PreOrder, false>` |
| `ReversePreOrder()` | **`<PostOrder, true>`** |
| `PostOrder()` | `<PostOrder, false>` |
| `ReversePostOrder()` | **`<PreOrder, true>`** |

**Pregunta típica: ¿por qué `ReversePreOrder` usa `PostOrder`?**
El preorden visita (raíz, izq, der). Leído al revés queda (der, izq, raíz), que es un **postorden en espejo** (primero la derecha). Por eso el reverso del preorden es el postorden con `Reverse = true`, y viceversa.

- **Líneas 243–246:** `begin()/end()` y `rbegin()/rend()` usan `ForwardIterator` y `BackwardIterator`, definidos en **`containers/core/traits.h`, líneas 28–29** como InOrder normal y en reversa. Así funciona `for (auto& n : tree)`.

### 1.3 Dónde se usan: `Demos.cpp`

- **`concept TreeLike` (líneas 32–40):** exige `InOrder()`, `PreOrder()` y `PostOrder()`.
- **`CheckTree` (línea 407):** usa `InOrder()` para verificar que el árbol siga ordenado.
- **`TestTreeTraversals` (líneas 415–434):** el test principal.
  - Imprime los 6 recorridos (418–423).
  - Usa `PreOrder` con `for_each` (425–428).
  - `CheckReverse` (430–432) verifica que cada "Reverse" sea exactamente el normal al revés.
  - Al final imprime `"los 6 recorridos OK"`.
- **Líneas 537 y 542:** `PreOrder()` y `PostOrder()` en la clase de demo que detecta nodos desbalanceados.

---

## 2. El `remove` del BinaryTree

> **Respuesta corta:** "Está en `containers/trees/binarytree.h`, en `remove()` (línea 188). Busca el nodo con `find_node`, lo saca con `unlink`, lo borra y llama al hook `after_remove`, que el AVL sobrescribe para rebalancear. Con dos hijos **no copia el valor**: mueve el nodo sucesor a la posición del borrado, y así ningún puntero a otro valor queda inválido."

### 2.1 El método

```cpp
bool remove(const value_type& value) {
    std::lock_guard lock(this->m_mutex);      // thread-safe
    NodePtr node = find_node(value);          // 1. buscar
    if (!node) return false;
    auto [parent, side] = unlink(node);       // 2. sacarlo del árbol
    delete node;                              // 3. liberar
    --m_size;
    after_remove(parent, side);               // 4. hook (el AVL rebalancea aquí)
    return true;
}
```

### 2.2 Las funciones auxiliares (`protected`)

| Línea | Función | Qué hace |
|---|---|---|
| 65 | `find_node` | Búsqueda bajando con `m_comp`, en O(h) |
| 95 | `after_remove` (virtual) | Hook; vacío en el BST |
| 96 | `replacement` (virtual) | Elige el sucesor; en el BST es el mínimo del subárbol derecho |
| 104 | `side_of` | `false` si es hijo izquierdo, `true` si es derecho |
| 108 | `link_of` | **Referencia** al puntero que apunta al nodo: `padre->m_pChild[lado]` o `m_root` |
| 112 | `take_place` (virtual) | Hook; vacío en el BST |
| 114 | `detach` | Saca un nodo con 0 o 1 hijo |
| 120 | `unlink` | Saca cualquier nodo y devuelve desde dónde rebalancear |

### 2.3 `detach(node)`: saca un nodo con 0 o 1 hijo

```cpp
void detach(NodePtr node) {
    NodePtr child = node->m_pChild[0] ? node->m_pChild[0] : node->m_pChild[1];
    link_of(node) = child;
    if (child) child->m_pParent = node->m_pParent;
}
```

```
    P              P
    |              |
  node    →      child        (node queda suelto, no se borra)
    |
  child
```

- Conecta el padre del nodo directamente con el hijo del nodo.
- Solo sirve si el nodo tiene a lo sumo un hijo; con dos, uno se perdería.
- No hace `delete`.

### 2.4 `unlink(node)`: saca cualquier nodo

Devuelve `{parent, side}`: el nodo donde empieza a perderse altura y de qué lado. Es lo que necesita `after_remove`.

```cpp
std::pair<NodePtr, bool> unlink(NodePtr node) {
    if (!node->m_pChild[0] || !node->m_pChild[1]) {
        std::pair<NodePtr, bool> origin{node->m_pParent, side_of(node)};
        detach(node);
        return origin;
    }
    NodePtr repl = replacement(node);
    std::pair<NodePtr, bool> origin{repl->m_pParent == node ? repl : repl->m_pParent, side_of(repl)};
    detach(repl);                          // 1. saca al sucesor de su lugar
    for (bool s : {false, true}) {         // 2. le pasa los hijos del nodo
        repl->m_pChild[s] = node->m_pChild[s];
        if (repl->m_pChild[s]) repl->m_pChild[s]->m_pParent = repl;
    }
    link_of(node) = repl;                  // 3. lo cuelga del padre del nodo
    repl->m_pParent = node->m_pParent;
    take_place(repl, node);                // 4. la subclase copia sus datos
    return origin;
}
```

**Los 3 casos clásicos:**
1. **Hoja:** `detach` pone `nullptr` en el puntero del padre.
2. **Un hijo:** `detach` conecta el padre con ese hijo.
3. **Dos hijos:** el sucesor (que tiene a lo sumo un hijo porque es un extremo) se saca con `detach`, recibe los hijos de `node` y se cuelga del padre de `node`.

**Desde dónde rebalancear (`origin`):** se calcula **antes** de mover punteros, porque después ya no se puede.
- Si el sucesor era **hijo directo** de `node`, queda en el lugar de `node` y su lado `side` es el que perdió altura, así que `origin = {repl, side}`.
- Si no, `origin = {padre viejo del sucesor, lado del que salió}`.

### 2.5 Antes vs ahora (por qué se cambió)

**Antes** se copiaba el valor del sucesor dentro del nodo y se borraba el nodo del sucesor:

```cpp
static_cast<GeneralNode<value_type>&>(*node) = *repl;   // copia el valor
node = repl;                                            // borra el nodo del sucesor
```

```
borrar 20:       copia 25 en el nodo de 20      borra el nodo original de 25
     20                 25 ← mismo nodo               25
    /  \               /  \                          /  \
  10    30           10    30                      10    30
       /                  /
     25 ← nodo B        25 ← nodo B (se libera)
```

Problema: un puntero o referencia al 25 queda inválido. **Borrar 20 rompía una referencia a 25.** En la `HashTable`:

```cpp
Value& a = ht["a"];
ht.remove("b");      // si "a" era el sucesor de "b", su nodo se libera
a = 5;               // use-after-free
```

**Ahora** se mueve el nodo y no se copia nada:

```
borrar 20:       saca a 25 y lo pone donde estaba 20      borra el nodo 20
     20                                                       25 ← nodo B (el mismo)
    /  \                                                     /  \
  10    30                                                 10    30
       /
     25 ← nodo B
```

| | Antes | Ahora |
|---|---|---|
| Nodo que se libera | el del sucesor | el que se borra |
| Copia el valor | sí | no |
| Punteros a otras claves | podían quedar inválidos | siguen válidos (como `std::map`) |
| Costo con valores pesados | una copia por borrado | ninguna |
| Forma y valores del árbol | iguales | iguales |
| Complejidad | O(h) | O(h) |

**Verificación:** prueba de estrés con ASan/UBSan (200 rondas de inserciones y borrados aleatorios en AVL y BST) que comprueba padres, balances, tamaño, orden y que los punteros de `insert_unique` sigan válidos. La salida de `./main` es idéntica antes y después del cambio.

### 2.6 Dónde se usa

- `containers/hashing/hashtable.h`, línea 76: `HashTable::remove(key)` llama a `m_tree.remove(Entry(key))`.
- `Demos.cpp`:
  - **`TestTreeRemove` (línea 436):** borra 20, 60, 50 y 99 (99 no existe y devuelve `false`). Tras cada borrado verifica con `contains` y `CheckTree`.
  - **`DemoAVLStepByStep` (línea 597)** y **`DemoHashTableStepByStep` (línea 619):** borrados paso a paso con rotaciones.
  - **`concept TreeLike` (línea 38):** exige `remove(key)`.

**Complejidad:** O(h). En el BST es O(n) en el peor caso; en el AVL, O(log n).

---

## 3. El `remove` en el AVL

`containers/trees/avl.h` no reescribe `remove`: solo sobrescribe los hooks.

| Línea | Hook | Qué hace |
|---|---|---|
| 44 | `after_remove(parent, side)` | Sube desde `parent` ajustando `m_balance`; si llega a ±2 rota con `redistribute`. Se detiene cuando la altura del subárbol deja de cambiar |
| 55 | `replacement(node)` | Toma el sucesor del lado **más pesado**, para desbalancear menos |
| 60 | `take_place(repl, node)` | `repl->m_balance = node->m_balance` |

### ¿Por qué hace falta `take_place`?

En el AVL, `m_balance = altura(derecho) - altura(izquierdo)`. Describe **los subárboles que cuelgan del nodo**, no su valor.

Cuando `repl` ocupa el lugar de `node`, recibe los hijos de `node`, así que también le corresponde el balance de `node`. El que tenía antes era de cuando estaba abajo (por ejemplo, una hoja con `0`).

```
antes:                      después de unlink, sin take_place:
       20 [b=+1]                   25 [b=0]   ← balance viejo (incorrecto)
      /  \                        /  \
    10    30 [b=-1]             10    30
   /     /  \                  /        \
  5    25    40               5          40
              \                            \
              45                           45
```

Sin `take_place`, `after_remove` creería que la raíz estaba equilibrada cuando en realidad estaba cargada a la derecha (+1), y podría no rotar cuando debe. Con `take_place`, 25 empieza con el `+1` de 20, y `after_remove` lo ajusta al subir desde 30.

**Antes no hacía falta** porque se copiaba el valor y el nodo de 20 conservaba su propio `m_balance`. Ahora el nodo que queda en esa posición es otro.

**Patrón de diseño:** la base hace la parte común del árbol y las subclases completan lo suyo con hooks (`after_insert`, `after_remove`, `replacement`, `take_place`, `print_node`, `height`). Un Red-Black copiaría el color en `take_place`.

---

## 4. `using Parent::side_of`

```cpp
protected:
    using Parent::side_of;
```

`side_of` es un método `static protected` de `BinaryTree`. El AVL lo usa en `after_insert` y `after_remove`.

**¿Por qué el `using`?** Por el **two-phase lookup** de los templates. `AVLTree` hereda de `BinaryTree<Traits, Ops>`, que **depende de un parámetro del template**. Al leer el template, el compilador no busca nombres sin calificar en esa clase base, porque todavía no sabe cómo será. Si se escribe solo `side_of(node)`, da el error:

```
error: 'side_of' was not declared in this scope
```

Formas de arreglarlo:

```cpp
this->side_of(node)      // 1. calificar con this-> cada vez
Parent::side_of(node)    // 2. calificar con Parent:: cada vez
using Parent::side_of;   // 3. declararlo una vez y usar side_of(node)
```

Se eligió la 3. Por la misma razón están `using typename Parent::Node;`, `using Parent::height;`, etc.

Al estar bajo `protected:`, `side_of` sigue siendo protegido en `AVLTree`. Bajo `public:` quedaría visible desde fuera.

---

## 5. La visualización del árbol

> **Respuesta corta:** "El dibujo está en `containers/core/visualization.h`. El árbol solo expone una vista (`struct View` en `binarytree.h`), y los métodos `print_tree`/`visualize` se heredan de `traversalops.h`. El árbol no sabe dibujarse y el dibujo no conoce el árbol: se conectan con el concept `TreeView`."

### 5.1 Capa 1, el dibujo: `containers/core/visualization.h` (`namespace visual`)

| Línea | Qué es |
|---|---|
| 20 | **`concept TreeView`**: lo que necesita algo para dibujarse como árbol: `root()`, `child(h, lado)`, `valid(h)`, `label(os, h)` |
| 28 | `concept HasTreeView`: el contenedor tiene `tree_view()` |
| 48 | `enum class ColorMode { Auto, Always, Never }` |
| 50 | **`enum class Layout { Vertical, Sideways, Cursor }`**: los 3 estilos |
| 54–62 | `namespace style`: la paleta de colores (sección 6) |
| 64–85 | `class Painter`: aplica los colores (sección 6) |
| 118 | `sideways()`: árbol acostado con ramas `┌────` / `└────` |
| 135 | `place()`: posiciona cada nodo con códigos de cursor de la terminal |
| 156–162 | `struct Block` + `layout()`: arma el árbol vertical como bloques de texto que se juntan |
| 251 / 255 / 264 | `print_sideways` / `print_vertical` / `print_cursor` |
| 274 | **`print_tree(os, view, layout)`**: la entrada pública; un `switch` elige el estilo |

### 5.2 Capa 2, la vista del árbol: `containers/trees/binarytree.h`

- **`struct View` (línea 230)** y **`tree_view()` (línea 241):** adaptan el `BinaryTree` al concept `TreeView` sin exponer la implementación interna.
- **`print_node` (línea 97, virtual):** define qué texto lleva cada nodo.
  - `containers/trees/avl.h`, línea 69: el AVL lo sobrescribe para mostrar `valor[balance]`.

### 5.3 Capa 3, los métodos que se llaman: `containers/core/traversalops.h`

- **`print_tree(os, layout)` (línea 121)** y **`visualize(os)` (línea 136):** `BinaryTree` los hereda de `Ops`. Llaman a `visual::print_tree(os, self.tree_view(), layout)`.
- `containers/hashing/hashtable.h`, líneas 114–120: la `HashTable` los pasa al AVL interno (`m_tree.print_tree(...)`).

### 5.4 Dónde se usa: `Demos.cpp`

- `TestVisualize` (línea 201).
- `tree.print_tree(std::cout, visual::Layout::Sideways / Cursor)` en las líneas 445–473.

**Ventaja del diseño:** el `Heap` también se dibuja como árbol (`Heap.h:68` tiene su propio `tree_view()`) con el mismo código, aunque por dentro es un vector.

---

## 6. Los colores: `namespace style` y `Painter`

```cpp
namespace style {
inline constexpr std::string_view edge = "2;37";
inline constexpr std::string_view value = "1;36";
inline constexpr std::string_view index = "2;33";
inline constexpr std::string_view head = "1;32";
inline constexpr std::string_view end = "1;31";
inline constexpr std::string_view loop = "1;35";
inline constexpr std::string_view levels[] = {"1;93", "1;96", "1;92", "1;95", "1;94", "1;91"};
} // namespace style
```

Es la **paleta de colores**. Cada string es un **código ANSI** que la terminal interpreta para cambiar el color o el estilo del texto.

### 6.1 Cómo se lee un código

`"1;36"` son atributos separados por `;`.

- **Estilo:** `1` = negrita/brillante, `2` = tenue.
- **Color:**

| 31 | 32 | 33 | 34 | 35 | 36 | 37 |
|---|---|---|---|---|---|---|
| rojo | verde | amarillo | azul | magenta | cian | blanco/gris |

Del 90 al 97 son las versiones **claras** (`91` = rojo claro, `93` = amarillo claro…).

### 6.2 Para qué se usa cada uno

| Nombre | Código | Color | Dónde aparece |
|---|---|---|---|
| `edge` | `2;37` | gris tenue | ramas del árbol (`┌──┐ └ ┴`), flechas `->` de listas, bordes `│ []` del vector |
| `value` | `1;36` | cian brillante | valores en listas y vectores |
| `index` | `2;33` | amarillo tenue | índices debajo de las celdas del vector |
| `head` | `1;32` | verde brillante | `head` al inicio de una lista |
| `end` | `1;31` | rojo brillante | `null` al final de una lista |
| `loop` | `1;35` | magenta brillante | `(vuelve a head)` en listas circulares |
| `levels[]` | 6 colores claros | amarillo, cian, verde, magenta, azul, rojo | **nodos del árbol, un color por nivel** |

Las ramas son tenues a propósito, para que lo que resalte sean los valores.

### 6.3 `Painter`: cómo se aplica (líneas 64–85)

```cpp
std::string operator()(std::string_view code, std::string_view text) const {
    if (!m_on || text.empty()) return std::string(text);
    return "\033[" + std::string(code) + 'm' + std::string(text) + "\033[0m";
}
```

- `\033[` es el carácter ESC + `[`: avisa a la terminal que viene un código.
- `m` cierra el código.
- `\033[0m` **reinicia** el color, para que lo que sigue no quede pintado.

Ejemplo: `paint(style::end, "null")` produce `"\033[1;31mnull\033[0m"`, que se ve como **null** en rojo.

**`level(depth, text)`** usa `levels[depth % 6]`: la raíz sale amarilla, sus hijos cian, los nietos verdes… Desde el nivel 6 los colores se repiten por el `%`.

**`enabled(os)`** decide si pintar:
1. Si `color_mode` es `Always` o `Never`, se hace eso.
2. Si existe la variable de entorno `NO_COLOR` (convención estándar), no pinta.
3. Solo pinta si la salida es `cout`/`cerr` **y además es una terminal real** (`isatty`). Si rediriges a un archivo (`./main > out.txt`) o usas un `stringstream`, sale texto plano sin códigos.

### 6.4 ¿Por qué `inline constexpr std::string_view`?

- **`constexpr`:** constantes conocidas al compilar.
- **`std::string_view`:** apunta al literal sin crear un `std::string`, así que no reserva memoria.
- **`inline`:** el `.h` lo incluyen varios `.cpp` (`main.cpp`, `Demos.cpp`); `inline` garantiza una sola definición y evita el error *multiple definition* al enlazar.
- **`namespace style`:** agrupa los colores (`style::edge`); para cambiar la paleta se toca solo este bloque.

---

## 7. Respuestas cortas

| Pregunta | Respuesta |
|---|---|
| ¿Dónde están los iteradores? | `containers/trees/binarytreeiterator.h`: una clase `BinaryTreeIterator<Node, Order, Reverse>` con políticas por orden |
| ¿Dónde se exponen? | `containers/trees/binarytree.h`, líneas 248–253 (`InOrder()`, `PreOrder()`, …) |
| ¿Dónde se prueban? | `Demos.cpp`, `TestTreeTraversals` (línea 415) con `CheckReverse` |
| ¿Por qué no usan pila? | Suben por `m_pParent`; memoria O(1) |
| ¿Por qué `ReversePreOrder` usa `PostOrder`? | El reverso de (raíz, izq, der) es (der, izq, raíz), que es un postorden en espejo |
| ¿Dónde está el remove? | `containers/trees/binarytree.h`, `remove()` (línea 188) → `unlink` (120) → `detach` (114) |
| ¿Qué pasa con dos hijos? | Se mueve el nodo sucesor a la posición del borrado; no se copia el valor |
| ¿Por qué no copiar el valor? | Copiar invalidaba punteros/referencias a otra clave (bug en la `HashTable`) |
| ¿Cómo rebalancea el AVL al borrar? | Hook `after_remove` en `containers/trees/avl.h` (línea 44) |
| ¿Qué hace `take_place`? | Pasa el `m_balance` del nodo borrado al sucesor que ocupa su lugar |
| ¿Para qué `using Parent::side_of`? | Two-phase lookup: la base depende del template y sus nombres no se ven sin calificar |
| ¿Dónde está la visualización? | `containers/core/visualization.h` (dibujo) + `View` en `binarytree.h` + `print_tree` en `traversalops.h` |
| ¿Qué son los códigos `"1;36"`? | Códigos ANSI: estilo;color. `Painter` los envuelve en `\033[...m texto \033[0m` |
| ¿Por qué no se ven códigos raros en un archivo? | `Painter::enabled` solo pinta si la salida es una terminal (`isatty`) |
