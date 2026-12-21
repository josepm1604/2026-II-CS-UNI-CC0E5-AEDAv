# Guía Detallada de `RTree` (Árbol R Espacial)

> **Archivos involucrados**
> - Implementación principal: [`containers/trees/RTree.h`](../containers/trees/RTree.h) (`Rect`, `RTreeNodeConcept`, `RTreeNode`, `RTree`)
> - Traits y concepts: [`containers/core/traits.h`](../containers/core/traits.h) (`RTreeTraits`, `RTreeTraitsConcept`)
> - Alias público: [`containers/aliases.h`](../containers/aliases.h) (`RTreeOf<Coordinate, Order>`)
> - Mixins y concurrencia: [`containers/core/traversalops.h`](../containers/core/traversalops.h) (`SerializableTraversalOps`, `LockableOp`, `PrintableOp`, `ReadableOp`, `VisualOp`, `FileOp`)
> - Serialización: [`containers/core/container_stream.h`](../containers/core/container_stream.h) (`StreamWritable`, `StreamReadable`) y [`containers/core/GeneralNode.h`](../containers/core/GeneralNode.h)
> - Visualización en terminal: [`containers/visual/visualization.h`](../containers/visual/visualization.h)
> - Visualización 3D externa (VTK / ParaView): [`view_vtk.py`](../view_vtk.py)
> - Interfaz interactiva: [`containers/visual/Tui.cpp`](../containers/visual/Tui.cpp) (`RTreeTab`)

---

## 1. Estructura y Arquitectura

Un **Árbol R** (`RTree`, Guttman 1984) es un índice espacial balanceado para objetos bidimensionales representados por sus **rectángulos mínimos envolventes (MBR — *Minimum Bounding Rectangle*)**. Cada nodo agrupa rectángulos espacialmente cercanos; en las hojas las entradas guardan `(rectángulo, ref)` y en los nodos internos guardan `(MBR_del_hijo, unique_ptr<hijo>)`. A diferencia del B+Tree, **no existe un orden total lineal** entre rectángulos y los MBR de nodos hermanos pueden **solaparse**.

### 1.1 Diagrama de clases y componentes

```mermaid
classDiagram
    class SerializableTraversalOps {
        #mutable recursive_mutex m_mutex
        +operator<<()
        +operator>>()
        +print_tree()
        +visualize()
        +save() / load()
    }
    class Rect~Coord~ {
        +Coord minx, miny, maxx, maxy
        +valid() Bool
        +area() Coord
        +united(o) Rect
        +enlargement(o) Coord
        +intersects(o) Bool
        +contains(o) Bool
        +distance2(x, y) Coord
    }
    class RTree~Traits, Ops~ {
        -Page m_root
        -Count m_size
        +insert(rect, ref)
        +insert_point(x, y, ref)
        +remove(rect, ref) Bool
        +search(window, func) Count
        +nearest(x, y) optional~Node~
        +bounds() value_type
        +validate() Bool
        +write_stream() / read_stream()
        +write_vtk() / save_vtk()
        +tree_view() View
    }
    class RTreeNode~Traits~ {
        -Storage~Entry~ m_entries
        -Index m_capacity
        -Bool m_leaf
        +insert(rect, ref) OwnedNode
        +grow(sibling)
        +remove(rect, ref, orphans) Bool
        +condense_root()
        +search(window, f) Count
        +nearest(x, y, best, found)
        +mbr() value_type
        +levels(out)
    }
    class Entry {
        +value_type rect
        +ref_type ref
        +OwnedNode child
    }

    SerializableTraversalOps <|-- RTree
    RTree *-- RTreeNode : m_root
    RTreeNode *-- Entry : m_entries
    Entry *-- Rect : rect
    Entry *-- RTreeNode : child (unique_ptr)
```

### 1.2 Primitiva geométrica `Rect<Coord>`

Definida al inicio de `RTree.h` (líneas 27–63), representa un rectángulo alineado a los ejes con bordes inclusivos:

- `valid()`: comprueba `minx <= maxx && miny <= maxy`.
- `area()`: `(maxx - minx) * (maxy - miny)`.
- `united(o)`: MBR unión `{min(minx), min(miny), max(maxx), max(maxy)}`.
- `enlargement(o)`: incremento de área `united(o).area() - area()`.
- `intersects(o)`: `minx <= o.maxx && o.minx <= maxx && miny <= o.maxy && o.miny <= maxy`.
- `contains(o)`: inclusión completa de `o` dentro de `*this`.
- `distance2(x, y)`: distancia euclídea al cuadrado desde `(x, y)` al rectángulo (`0` si el punto está dentro):
  ```cpp
  Coord dx = std::max({minx - x, Coord{}, x - maxx});
  Coord dy = std::max({miny - y, Coord{}, y - maxy});
  return dx * dx + dy * dy;
  ```
- Operadores de stream: `operator<<` escribe `minx miny maxx maxy` preservando `std::numeric_limits<Coord>::max_digits10` en punto flotante para evitar pérdida de precisión en round-trip; `operator>>` lee los 4 valores.

### 1.3 Traits, Concepts y Alias

En `containers/core/traits.h`:

```cpp
template <typename Coordinate = Real, Count Order = 4, typename R = Ref>
    requires std::is_arithmetic_v<Coordinate> && (Order >= 4)
struct RTreeTraits {
    using coord_type = Coordinate;
    using value_type = Rect<Coordinate>;
    using ref_type = R;
    using Node = GeneralNode<value_type, R>;
    using Index = Offset;
    template <typename E> using Storage = Array<ArrayTraits<E>>;
    using Page = RTreeNode<RTreeTraits>;
    static constexpr Index order = Order;
};
```

- **Orden mínimo `min_order = 4`**: con menos de 4, una división con `min_fill = capacity / 2` no garantiza dejar dos nodos válidos con al menos `min_fill` entradas.
- **Almacenamiento**: `Array<ArrayTraits<Entry>>` (contenedor propio del proyecto).
- **Concepts**: `RTreeTraitsConcept<Traits>` (exige `coord_type` aritmético y `order >= 4`) y `RTreeNodeConcept<Page>`.
- **Alias** (`containers/aliases.h`): `RTreeOf<Coordinate = Real, Order = 4>`.

---

## 2. Lógica, Invariantes y Complejidad

### 2.1 Invariantes del R-Tree

Con capacidad máxima $M = \text{order} \ge 4$ y llenado mínimo $m = \lfloor M / 2 \rfloor$ (`min_fill()`):

1. **Validez geométrica**: Todo rectángulo cumple `e.rect.valid()`.
2. **Coherencia hoja/interno**: En hoja, `e.child == nullptr`; en interno, `e.child != nullptr`.
3. **Ocupación**: Todo nodo no raíz tiene $m \le \text{size}() \le M$. La raíz hoja puede tener $[0, M]$; la raíz interna tiene al menos $2$ hijos.
4. **Exactitud del MBR**: En cada nodo interno, `e.rect == e.child->mbr()` exactamente.
5. **Altura uniforme**: Todas las hojas se encuentran a la misma profundidad.
6. **Duplicados permitidos**: Se admiten múltiples entradas con el mismo rectángulo (incluso misma referencia).

### 2.2 Complejidad algorítmica

| Operación | Caso típico | Peor caso | Notas |
| :--- | :--- | :--- | :--- |
| `insert(rect, ref)` | $O(\log_M n)$ | $O(M^2 \log_M n)$ | Split cuadrático de Guttman es $O(M^2)$ por nodo desbordado. |
| `remove(rect, ref)` | $O(\log_M n)$ | $O(n)$ | Puede explorar ramas solapadas y reinsertar entradas huérfanas. |
| `search(window, f)` | $O(\log_M n + k)$ | $O(n)$ | Poda subárboles cuyo MBR no intersecta `window`. |
| `nearest(x, y)` | $O(\log_M n)$ | $O(n)$ | *Branch-and-bound* ordenando hijos por `distance2`. |
| `bounds()` / `height()` | $O(M)$ / $O(\log_M n)$ | — | `bounds()` une entradas de la raíz. |
| `validate()` | $O(n)$ | $O(n)$ | Verifica todas las invariantes recursivamente. |

---

## 3. Código a Detalle y Métodos Importantes

### 3.1 Inserción y Selección de Subárbol (`choose`, `insert`, `grow`)

- **`choose(rect)`** (líneas 115–127): recorre los hijos del nodo interno y elige el que sufre el **menor crecimiento de área** (`enlargement(rect)`); en caso de empate, elige el hijo con **menor área actual**.
- **`insert(rect, ref)`** (líneas 221–234):
  ```cpp
  OwnedNode insert(const value_type& rect, const ref_type& ref) {
      if (m_leaf) {
          m_entries.push_back({rect, ref, nullptr});
      } else {
          Count i = choose(rect);
          OwnedNode sibling = m_entries[i].child->insert(rect, ref);
          m_entries[i].rect = m_entries[i].child->mbr();
          if (sibling) {
              value_type box = sibling->mbr();
              m_entries.push_back({box, ref_type{}, std::move(sibling)});
          }
      }
      return size() > m_capacity ? split() : nullptr;
  }
  ```
  Al regresar de la recursión, actualiza el MBR del hijo elegido y, si hubo división, agrega el nuevo hermano `sibling`. Si el nodo actual excede `m_capacity`, llama a `split()` y devuelve el hermano hacia arriba.
- **`grow(sibling)`** (líneas 237–246): invocado por `RTree::place` cuando la raíz se divide. Mueve las entradas actuales a un nuevo hijo `left`, convierte la raíz en nodo interno (`m_leaf = false`) e inserta `{left->mbr(), left}` y `{sibling->mbr(), sibling}`.

### 3.2 División Cuadrática de Guttman (`split`, líneas 130–169)

El objetivo es repartir las $M + 1$ entradas en dos grupos (`group_a` = `m_entries`, `group_b` = `sibling->m_entries`) minimizando el área total y el solapamiento:

1. **Elección de semillas (`PickSeeds`)**: prueba todos los pares $(i, j)$ y calcula el área desperdiciada:
   $$\text{waste}(i, j) = \text{area}(\text{rect}_i \cup \text{rect}_j) - \text{area}(\text{rect}_i) - \text{area}(\text{rect}_j)$$
   Selecciona el par `(seed_a, seed_b)` con **mayor desperdicio** (los dos rectángulos que peor convivirían en el mismo nodo) y coloca uno en cada grupo.
2. **Distribución del resto**: para cada entrada restante:
   - Si a un grupo le faltan exactamente los elementos restantes para alcanzar `min_fill()` (`group.size() + left == need`), se asignan obligatoriamente a ese grupo.
   - En otro caso, se elige el grupo cuyo MBR sufre **menor `enlargement`**; en empate, el de **menor área actual**; en segundo empate, el de **menor cantidad de entradas**.
   - Se actualiza el MBR del grupo elegido (`box_a` o `box_b`).

### 3.3 Eliminación y Reinserción de Huérfanos (`remove`, `collect`, `condense_root`)

A diferencia del B+Tree (que pide prestado o fusiona con hermanos adyacentes), en un R-Tree no hay hermanos "adyacentes" en un orden 1D. Se aplica la estrategia clásica de **condensación por reinserción** (Guttman):

```cpp
Bool remove(const value_type& rect, const ref_type& ref) {
    std::lock_guard lock(this->m_mutex);
    Storage<typename Page::Entry> orphans;
    if (!m_root.remove(rect, ref, orphans)) return false;
    --m_size;
    m_root.condense_root();
    for (auto& orphan : orphans)
        place(orphan.rect, orphan.ref);
    m_root.condense_root();
    return true;
}
```

1. En `RTreeNode::remove`, solo desciende por hijos cuyo MBR **contiene** a `rect` (`m_entries[i].rect.contains(rect)`).
2. En la hoja, busca la primera entrada con `e.rect == rect && e.ref == ref` y la borra.
3. Al subir, si un hijo queda por debajo de `min_fill()`, se **disuelve**: `child.collect(orphans)` recolecta recursivamente todas sus entradas de hoja y el hijo se elimina del padre. Si sigue válido, se recalcula `m_entries[i].rect = child.mbr()`.
4. `condense_root()` elimina niveles redundantes si la raíz interna queda con 1 solo hijo (o la vuelve hoja si queda vacía).
5. Todas las entradas en `orphans` se reinsertan desde la raíz con `place(...)`, preservando el balance espacial.

### 3.4 Búsqueda por Ventana (`search`) y Vecino Más Cercano (`nearest`)

- **`search(window, f)`** (líneas 286–298): recorre `m_entries`; descarta de inmediato cualquier entrada con `!e.rect.intersects(window)`. Si es hoja, invoca `f(e.rect, e.ref)`; si es interno, desciende recursivamente.
- **`nearest(x, y, best, found)`** (líneas 309–328): algoritmo **branch-and-bound**:
  - En hoja: calcula `d = e.rect.distance2(x, y)` y actualiza `best` / `found`.
  - En interno: calcula `distance2(x, y)` para cada hijo, **ordena** los hijos de menor a mayor distancia, y los visita en ese orden. Apenas encuentra un hijo con `d >= best`, hace `break` (poda todos los hijos restantes porque ningún rectángulo dentro de ellos puede estar más cerca que `best`).

### 3.5 Resumen de métodos públicos de `RTree`

| Método | Firma / Retorno | Descripción |
| :--- | :--- | :--- |
| `insert(rect, ref)` | `void` | Valida `rect.valid()` (lanza `std::invalid_argument` si está invertido) e inserta. |
| `insert_point(x, y, ref)` | `void` | Inserta el punto como rectángulo degenerado `{x, y, x, y}`. |
| `remove(rect, ref)` | `Bool` | Elimina entrada exacta y reinserta huérfanos; `false` si no existe. |
| `search(window, func)` | `Count` | Llama a `func(rect, ref)` por cada intersección bajo mutex. |
| `count(window)` | `Count` | Cuenta intersecciones usando `search`. |
| `contains(rect, ref)` | `Bool` | Busca coincidencia exacta dentro de `search(rect, ...)`. |
| `nearest(x, y)` | `std::optional<Node>` | Vecino más cercano; `std::nullopt` si está vacío. |
| `bounds()` | `Rect<Coord>` | MBR global del árbol (`{0,0,0,0}` si vacío). |
| `clear()`, `size()`, `empty()`, `height()`, `order()` | varios | Gestión y métricas. |
| `validate()` | `Bool` | Verifica todas las invariantes geométricas y estructurales. |
| `write_stream` / `read_stream` | `ostream&` / `istream&` | Serialización textual `RTREE <n>`. |
| `write_vtk` / `save_vtk` | `ostream&` / `void` | Exportación 3D en formato VTK ASCII. |
| `tree_view()` | `View` | Adaptador `MultiwayTreeView` para `visualization.h`. |

---

## 4. Concurrencia

`RTree` hereda `LockableOp` a través de `SerializableTraversalOps`, obteniendo `mutable std::recursive_mutex m_mutex`.

- **Bloqueo en operaciones**: `insert`, `remove`, `search`, `nearest`, `bounds`, `clear`, `size`, `height`, `validate` y `write_stream` adquieren `std::lock_guard lock(this->m_mutex)`.
- **Reentrancia aprovechada**: `count()` y `contains()` llaman a `search()`, y `insert_point()` llama a `insert()`. Gracias a `std::recursive_mutex`, cualquier callback pasado a `search(window, func)` también puede invocar métodos del mismo `RTree` sin deadlock.
- **Intercambio y copia seguros**:
  - Constructor de copia: bloquea `other.m_mutex` mientras clona `other.m_root`.
  - `swap(other)`: usa `std::scoped_lock lock(this->m_mutex, other.m_mutex)`.
- **Minimización del tiempo de bloqueo en VTK (`write_vtk`)**: toma el mutex **solo** para extraer la instantánea de rectángulos y niveles (`m_root.levels(boxes)`), y libera el mutex antes de formatear y escribir el archivo VTK al stream:
  ```cpp
  Storage<std::pair<value_type, Index>> boxes;
  {
      std::lock_guard lock(this->m_mutex);
      if (m_size) m_root.levels(boxes);
  }
  // E/S fuera de la sección crítica
  ```
- **Seguridad en `read_stream`**: construye un `RTree loaded(order())` local sin bloquear `*this`, y solo si toda la lectura es exitosa hace `swap(loaded)` (que adquiere el mutex de forma atómica).

---

## 5. Mixins Usados

`RTree` no tiene iteradores lineales (`begin`/`end`), por lo que hereda de `SerializableTraversalOps` (`containers/core/traversalops.h`):

```cpp
using SerializableTraversalOps = TraversalOps<
    PrintableOp, ReadableOp, VisualOp, FileOp
>;
```

| Mixin | Qué aporta a `RTree` | Cómo se resuelve en tiempo de compilación |
| :--- | :--- | :--- |
| `LockableOp` | `mutable std::recursive_mutex m_mutex` | Añadido automáticamente por `TraversalOps`. |
| `PrintableOp` | `operator<<(ostream&, const RTree&)` | `RTree` no cumple `PrintableContainer`, pero sí `StreamWritable` → `container_stream::write` delega en `write_stream(os)`. |
| `ReadableOp` | `operator>>(istream&, RTree&)` | Cumple `StreamReadable` → `container_stream::read` delega en `read_stream(is)`. |
| `VisualOp` | `print_tree(os, layout)`, `visualize(os)` | Cumple `visual::HasTreeView` (por `tree_view()`) → toma mutex con `LockedTraversal::guard` y dibuja el árbol. |
| `FileOp` | `save(path)`, `load(path)` | Habilitados por `StreamWritable` / `StreamReadable`. (`save_records`/`load_records` quedan deshabilitados por concepts al no tener iteradores). |

---

## 6. Persistencia

`RTree` ofrece **dos tipos de persistencia**:

### 6.1 Persistencia de datos en texto (`write_stream`, `read_stream`, `save`, `load`)

- **Formato**:
  ```text
  RTREE 3
  (0 0 2 2,1)
  (1 1 3 3,2)
  (5 5 7 7,3)
  ```
- **`write_stream(os)`**: escribe la cabecera `RTREE <m_size>` y recorre todas las hojas con `m_root.each(...)` escribiendo `Node(rect, ref)` (formato `(minx miny maxx maxy,ref)`).
- **`read_stream(is)`**: verifica la etiqueta `"RTREE"`, lee `n` nodos validando `node.getValue().valid()`, los inserta en un `RTree loaded(order())` temporal y al final realiza `swap(loaded)`. Si algo falla, marca `failbit` y deja el árbol intacto.
- **`save(path)` / `load(path)`**: provistos por `FileOp`, abren `std::ofstream`/`std::ifstream` y delegan en `container_stream::write`/`read` lanzando `std::runtime_error` ante errores de E/S o formato.

### 6.2 Exportación geométrica 3D en VTK (`write_vtk`, `save_vtk`)

- **`write_vtk(os, gap = 1)`** (líneas 571–593):
  - Recolecta con `m_root.levels(boxes)` cada rectángulo junto a su nivel (`0` = entradas de hoja, `1` = MBR de hojas, `2` = internos, ..., `height` = raíz).
  - Genera un `DATASET POLYDATA` en formato VTK 3.0 ASCII donde cada rectángulo es un polígono de 4 vértices elevado en el eje $Z$ a altura `z = level * gap`.
  - Adjunta el atributo `CELL_DATA` escalar `level` para colorear cada nivel jerárquico.
- **`save_vtk(path, gap = 1)`**: escribe directamente a archivo (ej. `rtree.vtk`).
- **Visualización con `view_vtk.py`**: el script de ParaView (`make view`) carga `rtree.vtk` en modo `Surface With Edges`, opacidad `0.4`, coloreado por `('CELLS', 'level')`, permitiendo ver la jerarquía de MBRs apilados en 3D.

---

## 7. Print y Visualización

`RTree` expone `RTree::View` y `tree_view()` (líneas 604–633), cumpliendo `visual::MultiwayTreeView`:

```cpp
struct View {
    using Handle = const Page*;
    static constexpr std::string_view key_separator = ",";
    const RTree* tree;

    Handle root() const { return &tree->m_root; }
    Storage<Handle> children(Handle page) const {
        Storage<Handle> kids;
        if (!page->is_leaf())
            for (Index i = 0; i < page->size(); ++i)
                kids.push_back(page->entry(i).child.get());
        return kids;
    }
    Bool valid(Handle page) const { return page && page->size() > 0; }
    void label(std::ostream& os, Handle page) const {
        os << '[' << page->mbr() << ']';
        if (!page->is_leaf()) return;
        os << ' ';
        for (Index i = 0; i < page->size(); ++i)
            os << (i ? key_separator : "") << page->entry(i).ref;
    }
};
```

- **Etiqueta de nodo interno**: `[minx miny maxx maxy]` (el MBR que envuelve a sus hijos).
- **Etiqueta de hoja**: `[minx miny maxx maxy] id1,id2,...` (MBR de la hoja seguido de los `ref` de sus rectángulos).
- **Formas de imprimir**:
  1. `std::cout << rtree;` → formato serializado `RTREE <n>\n...` (`PrintableOp`).
  2. `rtree.print_tree(std::cout, layout)` / `rtree.visualize(std::cout)` → árbol jerárquico en cajas Unicode coloreadas por nivel (`VisualOp`).

---

## 8. Inserción en `Tui.cpp` (`RTreeTab`)

En [`containers/visual/Tui.cpp`](../containers/visual/Tui.cpp) (líneas 637–726), `RTree` se integra mediante `RTreeTab` (subclase de `ContainerTab`).

### 8.1 Estado inicial y registro
- **Alias local**: `using RBox = ::Rect<Real>;` (se usa `::Rect` para desambiguar respecto al `Rect` interno de la TUI que representa rectángulos de pantalla).
- **Contenedores internos**:
  - `RTreeOf<Real, 4> m_tree;`
  - `std::vector<std::pair<Ref, RBox>> m_entries;` — índice auxiliar para permitir eliminar por `id` sin obligar al usuario a reescribir las 4 coordenadas, y para listar las entradas en pantalla.
- **Datos precargados**: 6 rectángulos `{0,0,2,2}`, `{1,1,3,3}`, `{5,5,7,7}`, `{7,1,9,3}`, `{2,6,4,8}`, `{8,7,10,9}` con ids `1..6` (con orden 4, esto fuerza al menos un `split` inicial).
- **Registro en `App::App()`** (línea 1304): grupo `[2] Árboles`:
  ```cpp
  trees.tabs.push_back(std::make_unique<RTreeTab>());
  ```

### 8.2 Acciones interactivas (`actions()` y `run()`)

| Tecla | Etiqueta | Entrada esperada | Operación ejecutada |
| :---: | :--- | :--- | :--- |
| `a` | Insertar rectángulo | `minx miny maxx maxy` | Valida 4 reales y `box.valid()`; inserta en `m_tree` y `m_entries` |
| `d` | Eliminar por id | Entero (`id`) | Busca en `m_entries`, ejecuta `m_tree.remove(box, id)` y borra de `m_entries` |
| `s` | Buscar ventana | `minx miny maxx maxy` | `m_tree.search(box, ...)` y reporta los ids coincidentes |
| `n` | Más cercano a (x,y) | `x y` | `m_tree.nearest(*x, *y)` y muestra `id` y coordenadas del MBR ganador |
| `c` | Vaciar | *(ninguna)* | `m_tree.clear()` y `m_entries.clear()` |

### 8.3 Renderizado (`render(Screen& s, Rect a)`)

1. **Fila 0 (`a.y`)**: muestra el MBR global (`m_tree.bounds()`) y la altura (`m_tree.height()`).
2. **Fila 1 (`a.y + 1`)**: muestra el catálogo compacto de entradas `id:[minx miny maxx maxy]` iterando sobre `m_entries`.
3. **Desde fila 3 (`a.y + 3`)**: invoca `draw_tree(s, {a.x, a.y + 3, a.w, a.h - 3}, m_tree.tree_view(), m_sx, m_sy)`, dibujando la jerarquía de MBRs con soporte de scroll `(m_sx, m_sy)`.
