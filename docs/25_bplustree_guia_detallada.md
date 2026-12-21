# Guía Detallada de `BPlusTree` (Árbol B+)

> **Archivos involucrados**
> - Implementación principal: [`containers/trees/BPlusTree.h`](../containers/trees/BPlusTree.h)
> - Traits y concepts: [`containers/core/traits.h`](../containers/core/traits.h) (`BPlusTreeTraits`, `BPlusTreeTraitsConcept`, `OptionalLookup`, `RangeQueryable`)
> - Alias público: [`containers/aliases.h`](../containers/aliases.h) (`BPlusTreeOf<T, Compare, Order>`)
> - Mixins y concurrencia: [`containers/core/traversalops.h`](../containers/core/traversalops.h) (`SearchTraversalOps`, `LockableOp`, `VisualOp`, `FileOp`, etc.)
> - Serialización: [`containers/core/container_stream.h`](../containers/core/container_stream.h) y [`containers/core/GeneralNode.h`](../containers/core/GeneralNode.h)
> - Iterador base CRTP: [`containers/core/GeneralIterator.h`](../containers/core/GeneralIterator.h)
> - Visualización en terminal: [`containers/visual/visualization.h`](../containers/visual/visualization.h)
> - Interfaz interactiva: [`containers/visual/Tui.cpp`](../containers/visual/Tui.cpp) (`BPlusTreeTab`)

---

## 1. Estructura y Arquitectura

Un **Árbol B+** (`BPlusTree`) es un árbol de búsqueda multicamino balanceado donde **todas las entradas `(clave, ref)` viven exclusivamente en las hojas**, y los nodos internos solo almacenan **claves separadoras** que guían el descenso. Además, todas las hojas están enlazadas en una **lista doblemente enlazada** (`m_prev` y `m_next`), lo que permite recorridos ordenados y consultas de rango en tiempo lineal sobre los resultados sin necesidad de subir ni mantener pilas.

### 1.1 Diagrama de clases y componentes

```mermaid
classDiagram
    class SearchTraversalOps {
        #mutable recursive_mutex m_mutex
        +call()
        +rcall()
        +FirstThat()
        +RFirstThat()
        +operator<<()
        +operator>>()
        +print_tree()
        +visualize()
        +save() / load()
        +save_records() / load_records()
    }
    class BPlusTree~Traits, Ops~ {
        -Page m_root
        -Count m_size
        -Compare m_comp
        +insert(value, ref) Bool
        +remove(value) Bool
        +find(value) optional~value_type~
        +find_ref(value) optional~ref_type~
        +range(low, high, func) Count
        +ApplyFunction(func, args...)
        +validate() Bool
        +tree_view() View
    }
    class BPlusNode~Traits~ {
        -Storage~Node~ m_entries
        -Storage~OwnedNode~ m_child
        -Index m_capacity
        -Bool m_leaf
        -BPlusNode* m_next
        -BPlusNode* m_prev
        -Compare m_comp
    }
    class BPlusIterator~Page, Reverse~ {
        -Page* m_leaf
        -Index m_index
        +operator++()
    }
    class GeneralIterator~Derived, T~ {
        #pointer m_ptr
        #pointer m_pStart
        +operator*()
        +operator->()
        +operator==()
    }

    SearchTraversalOps <|-- BPlusTree
    BPlusTree *-- BPlusNode : m_root
    BPlusNode *-- BPlusNode : m_child (unique_ptr)
    BPlusNode --> BPlusNode : m_next / m_prev
    GeneralIterator <|-- BPlusIterator
    BPlusIterator --> BPlusNode : m_leaf
```

### 1.2 Traits, Concepts y Alias

En `containers/core/traits.h`:

```cpp
template <typename T, typename Comparator = std::less<T>, Count Order = 4, typename R = Ref>
    requires ComparatorFor<Comparator, T> && (Order >= 3)
struct BPlusTreeTraits {
    using value_type = T;
    using ref_type = R;
    using Compare = Comparator;
    using Node = GeneralNode<T, R>;
    using Index = Offset;
    template <typename E> using Storage = Array<ArrayTraits<E>>;
    using Page = BPlusNode<BPlusTreeTraits>;
    using ForwardIterator = BPlusIterator<Page, false>;
    using BackwardIterator = BPlusIterator<Page, true>;
    using ConstForwardIterator = BPlusIterator<const Page, false>;
    using ConstBackwardIterator = BPlusIterator<const Page, true>;
    static constexpr Index order = Order;
};
```

- **Almacenamiento interno (`Storage`)**: No usa `std::vector`, sino el contenedor propio `Array<ArrayTraits<E>>` del proyecto.
- **Índice (`Index = Offset`)**: Entero con signo, lo cual simplifica comparaciones con `0`, `i - 1`, y centinelas negativos (`leaf_depth = -1`).
- **Concepts de validación**:
  - `BPlusTreeTraitsConcept<Traits>`: exige `BidirectionalContainerTraits`, `OrderedTraits`, `ref_type`, `Index`, `Page` y `Traits::order >= 3`.
  - `BPlusPageConcept<Page>` (en `BPlusTree.h`): valida que la página soporte `insert`, `remove`, `search`, `seek`, `size`, `height`, `capacity`, `split_root`, `shrink_root`, `reset`, `swap`, construcción `(order, leaf)` y copia.
- **Alias de conveniencia** (`containers/aliases.h`):
  ```cpp
  template <typename T, typename Compare = std::less<T>, Count Order = 4>
  using BPlusTreeOf = BPlusTree<BPlusTreeTraits<T, Compare, Order>>;
  ```

### 1.3 Anatomía de `BPlusNode<Traits>`

Una única clase representa tanto nodos internos como hojas:

| Miembro | Tipo | Rol |
| :--- | :--- | :--- |
| `m_entries` | `Storage<Node>` (`Array<GeneralNode<T,R>>`) | En hoja: pares `(clave, ref)`. En interno: claves separadoras (`ref` por defecto). Puede llegar temporalmente a `m_capacity + 1` justo antes de `split()`. |
| `m_child` | `Storage<OwnedNode>` (`Array<unique_ptr<BPlusNode>>`) | Vacío en hojas. En internos: exactamente `size() + 1` hijos propios. |
| `m_capacity` | `Index` | Máximo de claves por nodo (`>= min_order = 3`). |
| `m_leaf` | `Bool` | `true` si es hoja, `false` si es nodo interno. |
| `m_next`, `m_prev` | `BPlusNode*` | Punteros no dueños que enlazan hojas consecutivas en orden ascendente/descendente. `nullptr` en internos y extremos. |
| `m_comp` | `[[no_unique_address]] Compare` | Comparador estricto débil; ocupa 0 bytes si es stateless (como `std::less<T>`). |

---

## 2. Lógica, Invariantes y Complejidad

### 2.1 Invariantes del Árbol B+

Con capacidad máxima $C = \text{order} \ge 3$ y mínimo de claves $m = \lfloor C / 2 \rfloor$ (`min_keys()`):

1. **Ocupación**: Todo nodo no raíz tiene $m \le \text{size}() \le C$. La raíz hoja puede tener $[0, C]$ claves; la raíz interna tiene al menos $1$ clave y $2$ hijos.
2. **Orden estricto**: Las claves dentro de cada nodo están estrictamente ordenadas (`m_comp(k[i-1], k[i])`). No se permiten duplicados.
3. **Particionamiento por separadoras**: En un nodo interno con $n$ separadoras $s_0 < s_1 < \dots < s_{n-1}$ y $n+1$ hijos $c_0, \dots, c_n$:
   - Toda clave en $c_0$ es $< s_0$.
   - Toda clave en $c_i$ ($0 < i < n$) cumple $s_{i-1} \le k < s_i$.
   - Toda clave en $c_n$ es $\ge s_{n-1}$.
   - Por esta convención $[s_{i-1}, s_i)$, el descenso usa `upper_bound(key)` (cantidad de separadoras $\le \text{key}$).
4. **Altura uniforme**: Todas las hojas están exactamente a la misma profundidad.
5. **Cadena de hojas consistente**: Recorrer `first_leaf()` vía `m_next` visita todas las hojas con `leaf->prev() == anterior`, en orden estrictamente creciente, sumando exactamente `m_size` entradas.

### 2.2 Complejidad algorítmica

| Operación | Complejidad Temporal | Notas |
| :--- | :--- | :--- |
| `insert(k, ref)` | $O(\log_C n)$ | Búsqueda binaria en cada nivel (`upper_bound`/`lower_bound`) + splits ascendentes. |
| `remove(k)` | $O(\log_C n)$ | Descenso + reparación (`borrow` o `merge`) hacia arriba. |
| `find` / `find_ref` / `contains` | $O(\log_C n)$ | Descenso directo con `leaf_for` + `lower_bound` en la hoja. |
| `lower_bound` / `upper_bound` | $O(\log_C n)$ | Una bajada `seek(k, after)`. |
| `range(low, high, f)` | $O(\log_C n + k)$ | $k$ = elementos en `[low, high]`. Baja una vez y camina por `m_next`. |
| `begin()` / `rbegin()` | $O(\log_C n)$ | Baja por el borde izquierdo (`first_leaf`) o derecho (`last_leaf`). |
| `++it` (iterador) | $O(1)$ | Solo incrementa índice o salta a `m_next` / `m_prev`. |
| `validate()` | $O(n)$ | Verifica subárbol recursivo + cadena completa de hojas. |

---

## 3. Código a Detalle y Métodos Importantes

### 3.1 Protocolo de estados (`BPlusStatus`)

Las operaciones recursivas sobre `BPlusNode` comunican al padre qué ocurrió mediante:

```cpp
enum class BPlusStatus { ok, overflow, underflow, duplicate, notfound };
```

### 3.2 Búsqueda y descenso (`lower_bound`, `upper_bound`, `leaf_for`, `search`, `seek`)

- **`upper_bound(key)`** (líneas 97–101): se usa en **nodos internos**. Si una clave coincide exactamente con una separadora $s_i$, `upper_bound` devuelve $i + 1$, dirigiendo al subárbol derecho donde realmente vive la clave (invariante $[s_i, s_{i+1})$).
- **`lower_bound(key)`** (líneas 90–94): se usa en **hojas** para localizar la primera entrada $\ge \text{key}$.
- **`matches(pos, key)`**: verifica equivalencia usando únicamente el comparador (`!m_comp(a, b) && !m_comp(b, a)`), sin exigir `operator==`.
- **`seek(key, after)`** (líneas 308–313):
  ```cpp
  Position seek(const value_type& key, Bool after) const {
      const BPlusNode* leaf = leaf_for(key);
      Index pos = after ? leaf->upper_bound(key) : leaf->lower_bound(key);
      if (pos >= leaf->size()) return {leaf->m_next, 0};
      return {leaf, pos};
  }
  ```
  Si la posición cae más allá del último elemento de la hoja, avanza automáticamente a la posición `0` de `leaf->m_next` (que puede ser `nullptr`, representando `end()`).

### 3.3 Inserción y División (`insert`, `split`, `split_child`, `split_root`)

```cpp
BPlusStatus insert(const value_type& key, const ref_type& ref) {
    if (m_leaf) {
        Index pos = lower_bound(key);
        if (matches(pos, key)) return BPlusStatus::duplicate;
        m_entries.insert(m_entries.begin() + pos, Node(key, ref));
    } else {
        Index i = upper_bound(key);
        BPlusStatus status = m_child[i]->insert(key, ref);
        if (status != BPlusStatus::overflow) return status;
        split_child(i);
    }
    return size() > m_capacity ? BPlusStatus::overflow : BPlusStatus::ok;
}
```

Cuando un nodo alcanza `m_capacity + 1` claves, su padre invoca `split_child(i)` que llama a `split(separator)`:

1. **Caso Hoja (`m_leaf == true`)**:
   - Parte en `from = m_entries.begin() + (size() + 1) / 2` (la izquierda conserva el techo de la mitad).
   - Mueve la mitad derecha a `sibling->m_entries`.
   - **Copia** (no mueve) la primera clave de `sibling` como `separator = Node(sibling->m_entries.front().getValue(), ref_type{})`. La entrada completa permanece en la hoja derecha.
   - Reenlaza la lista doble: `sibling->m_next = m_next`, `if (m_next) m_next->m_prev = sibling.get()`, `sibling->m_prev = this`, `m_next = sibling.get()`.
2. **Caso Interno (`m_leaf == false`)**:
   - Toma `mid = size() / 2`.
   - **Promueve** (mueve y elimina del hijo) `m_entries[mid]` como `separator`.
   - Mueve `m_entries[mid+1..]` y `m_child[mid+1..]` a `sibling`.
3. **División de raíz (`split_root`)**:
   - Cuando `m_root.insert(...)` devuelve `overflow`, `BPlusTree::insert` llama a `m_root.split_root()`.
   - Crea `left`, le transfiere el contenido de `m_root` vía `swap_contents`, ajusta `right->m_prev = left.get()` si era hoja, convierte `m_root` en interno con 1 separadora y 2 hijos (`left`, `right`). El árbol crece 1 nivel.

### 3.4 Eliminación y Reparación (`remove`, `repair`, `borrow_from_*`, `merge`, `shrink_root`)

Al eliminar en una hoja, si `size() < min_keys()` devuelve `BPlusStatus::underflow`. El padre ejecuta `repair(i)`:

```cpp
void repair(Index i) {
    if (i > 0 && m_child[i - 1]->has_spare()) borrow_from_left(i);
    else if (i < size() && m_child[i + 1]->has_spare()) borrow_from_right(i);
    else merge(i > 0 ? i - 1 : i);
}
```

- **`borrow_from_left(i)`**:
  - En hoja: mueve el último elemento del hermano izquierdo al inicio del hijo `i` y actualiza `m_entries[i - 1]` con la nueva primera clave de `c`.
  - En interno: rotación clásica bajando `m_entries[i - 1]` al inicio de `c`, pasando el último hijo de `l` a `c`, y subiendo la última clave de `l` al padre.
- **`borrow_from_right(i)`**: simétrico con el hermano derecho `i + 1`. En hoja actualiza `m_entries[i]` con la nueva primera clave de `r`.
- **`merge(j)`**: fusiona `m_child[j + 1]` dentro de `m_child[j]`:
  - En hoja: concatena entradas y puentea la lista doble (`l.m_next = r->m_next; if (r->m_next) r->m_next->m_prev = &l;`).
  - En interno: baja la separadora `m_entries[j]` al medio, concatena entradas e hijos.
  - Elimina `m_entries[j]` y `m_child[j + 1]` del padre (lo que puede causar `underflow` en el padre).
- **`shrink_root()`**: si la raíz es interna y se quedó sin claves (`m_entries.empty()`), reemplaza su contenido por su único hijo `m_child[0]` usando `swap_contents`. El árbol reduce su altura en 1.

### 3.5 Copia profunda, `relink`, `refresh` y `ApplyFunction`

- **Constructor de copia**: `BPlusNode(const BPlusNode& other)` clona recursivamente `m_entries` y `m_child`, pero deja `m_next`/`m_prev` en `nullptr`. Luego `BPlusTree(const BPlusTree& other)` llama a `copy.relink(previous)` (recorrido in-order de hojas) para reconstruir los enlaces dobles.
- **`ApplyFunction(func, args...)`** (líneas 640–645): `BPlusTree` **no** usa `ApplyFunctionOp` de `traversalops.h`, sino que define su propia versión:
  ```cpp
  template <typename Func, typename... Args> void ApplyFunction(Func&& func, Args&&... args) {
      std::lock_guard lock(this->m_mutex);
      for (auto it = begin(); it != end(); ++it)
          std::invoke(func, *it, args...);
      if (m_size) m_root.refresh();
  }
  ```
  Como `func` puede mutar las claves de las hojas (siempre que preserve el orden relativo), al terminar invoca `m_root.refresh()`, que recorre el árbol de abajo hacia arriba reescribiendo cada separadora interna como la menor clave de su subárbol derecho.

### 3.6 Iterador sin pila (`BPlusIterator`)

Hereda de `GeneralIterator<BPlusIterator<Page, Reverse>, BPlusEntryOf<Page>>` (CRTP). Usa *deducing this* de C++23 en `BPlusTree::begin/end/rbegin/rend` y `BPlusNode::entry/first_leaf/last_leaf` para evitar duplicar sobrecargas `const` y no-`const`.
- `Reverse == false`: avanza `m_index + 1` y, al llegar a `m_leaf->size()`, salta a `go(m_leaf->next(), 0)`.
- `Reverse == true`: retrocede `m_index - 1` y, al llegar a `0`, salta al último índice de `m_leaf->prev()`.

### 3.7 Resumen de métodos públicos de `BPlusTree`

| Método | Firma / Retorno | Descripción |
| :--- | :--- | :--- |
| `insert(v, ref)` | `Bool` | Inserta si no existe; `false` en duplicado. |
| `push_back(v, ref)` | `void` | Wrapper de `insert` para compatibilidad con `ReadableContainer` / streams. |
| `remove(v)` | `Bool` | Elimina clave y condensa raíz; `false` si no existe. |
| `find(v)` / `find_ref(v)` | `std::optional<...>` | Devuelve copia segura de la clave o referencia (`OptionalLookup`). |
| `contains(v)` | `Bool` | Comprueba existencia. |
| `range(low, high, func)` | `Count` | Invoca `func(node)` en `[low, high]` bajo mutex; retorna visitados. |
| `lower_bound(v)` / `upper_bound(v)` | `ConstForwardIterator` | Posición inicial/posterior en hojas (sin mutex). |
| `begin/end/rbegin/rend` | `BPlusIterator` | Iteradores forward y reversos (const/mutable según `Self`, sin mutex). |
| `ApplyFunction(f, args...)` | `void` | Mutación controlada de nodos + `m_root.refresh()`. |
| `size()`, `empty()`, `height()`, `order()`, `leaf_count()` | `Count` / `Bool` / `Index` | Métricas del árbol. |
| `clear()` | `void` | Resetea raíz a hoja vacía y `m_size = 0`. |
| `validate()` | `Bool` | Auditoría completa de todas las invariantes del B+Tree. |
| `swap(other)` | `void noexcept` | Intercambio seguro entre dos árboles con `std::scoped_lock`. |
| `tree_view()` | `View` | Adaptador `MultiwayTreeView` para `visualization.h`. |

---

## 4. Concurrencia

La seguridad en hilos proviene del mixin `LockableOp` (incluido automáticamente en `TraversalOps`), que provee:

```cpp
mutable std::recursive_mutex m_mutex;
```

### Política de bloqueo en `BPlusTree`

- **¿Por qué `std::recursive_mutex`?** Permite que un callback pasado a `call`, `rcall`, `range`, `FirstThat` o `ApplyFunction` llame de vuelta a métodos del mismo árbol (por ejemplo, `size()`, `contains()`, `find()`) sin provocar deadlock en el mismo hilo.
- **Bloqueo en operaciones individuales**: `insert`, `remove`, `find`, `find_ref`, `contains`, `clear`, `size`, `height`, `leaf_count`, `range`, `ApplyFunction` y `validate` toman `std::lock_guard lock(this->m_mutex)`.
- **Copia e intercambio sin deadlock**:
  - Constructor de copia: toma `std::lock_guard lock(other.m_mutex)` mientras clona `other.m_root`.
  - `swap(other)`: usa `std::scoped_lock lock(this->m_mutex, other.m_mutex)` para adquirir ambos mutexes atómicamente sin riesgo de deadlock por inversión de orden.
  - `LockableOp` **no copia el mutex** en copia/asignación; cada instancia mantiene su propio mutex.
- **Retorno por valor seguro (`OptionalLookup`)**: `find()` y `find_ref()` devuelven `std::optional<value_type>` / `std::optional<ref_type>` (copias), nunca punteros ni referencias internas que podrían invalidarse cuando otro hilo divida o fusione páginas tras liberar el mutex.
- **Operaciones SIN mutex**: `begin()`, `end()`, `rbegin()`, `rend()`, `lower_bound()` y `upper_bound()` **no toman el mutex** (documentado en código). Para iteración concurrente segura se debe usar `call`, `rcall`, `range`, `FirstThat` o `RFirstThat`, que sí envuelven el recorrido completo con `LockedTraversal::run`.

---

## 5. Mixins Usados

`BPlusTree` hereda por defecto de `SearchTraversalOps` (`containers/core/traversalops.h`):

```cpp
using SearchTraversalOps = TraversalOps<
    CallOp, RCallOp, FirstThatOp, RFirstThatOp,
    PrintableOp, ReadableOp, VisualOp, FileOp
>;
```

Y `TraversalOps<Ops...>` añade siempre `LockableOp`:

| Mixin | Qué aporta a `BPlusTree` | Detalle de integración |
| :--- | :--- | :--- |
| `LockableOp` | `mutable std::recursive_mutex m_mutex` | Base de sincronización para el árbol y `LockedTraversal`. |
| `CallOp` / `RCallOp` | `call(func, ...)`, `rcall(func, ...)` | Recorrido hacia adelante/atrás con mutex tomado; soporta predicados booleanos (parada temprana) o `void`. |
| `FirstThatOp` / `RFirstThatOp` | `FirstThat(pred, ...)`, `RFirstThat(pred, ...)` | Busca primer elemento que cumple el predicado en orden o reverso; lanza `std::runtime_error` si no hay. |
| `PrintableOp` | `operator<<(ostream&, const BPlusTree&)` | Habilita escritura `[(k1,r1),(k2,r2),...]` vía `container_stream::write`. |
| `ReadableOp` | `operator>>(istream&, BPlusTree&)` | Habilita lectura desde `[(k1,r1),...]` vía `container_stream::read`. |
| `VisualOp` | `print_tree(os, layout)`, `visualize(os)` | Toma el mutex con `LockedTraversal::guard` y delega en `visual::print_tree(os, self.tree_view(), layout)`. |
| `FileOp` | `save`, `load`, `save_records`, `load_records` | Persistencia en disco en ambos formatos (ver sección 6). |

> **Nota**: No incluye `ApplyFunctionOp` porque `BPlusTree` implementa su propio `ApplyFunction` para ejecutar `m_root.refresh()` después de mutar las hojas.

---

## 6. Persistencia

`BPlusTree` satisface ambos concepts de `container_stream.h`:
- `PrintableContainer`: tiene `Node`, `begin()`, `end()`, `operator<<` sobre `*begin()`.
- `ReadableContainer`: además tiene `clear()` y `push_back(value, ref)` (alias de `insert`).

Gracias a `PrintableOp`, `ReadableOp` y `FileOp`, soporta **dos formatos de persistencia**:

### 6.1 Formato de contenedor (`operator<<`, `operator>>`, `save`, `load`)
- **Formato**: `[(clave1,ref1),(clave2,ref2),...]` (en orden ascendente de las hojas). Las cadenas con caracteres especiales se entrecomillan y escapan automáticamente en `GeneralNode`.
- **Escritura (`save(path)`)**: llama a `container_stream::write(file, self)`, que internamente usa `self.call(...)` (con el mutex tomado) escribiendo cada `GeneralNode`.
- **Lectura (`load(path)`)**: lee a un `Array` temporal (`read_nodes`), construye un `BPlusTree temp` insertando con `push_back`, y solo si todo fue válido hace `destination = std::move(temp)` (**garantía fuerte ante errores**: si el archivo está corrupto, el árbol original no se modifica).

### 6.2 Formato de registros (`save_records`, `load_records`)
- **Formato**: una línea por entrada `ref valor` (ignora líneas vacías y comentarios `#...`; soporta `\r\n` de Windows con `trim_line`).
- **`save_records(path)`**: recorre con `self.call(...)` y escribe `node.getRef() << ' ' << node.getValue() << '\n'`.
- **`load_records(path)`**: construye un `BPlusTree loaded`, parsea cada línea (si `value_type` es `std::string`, toma el resto de la línea), inserta con `loaded.push_back(value, ref)` y al final asigna `self = std::move(loaded)`. Devuelve la cantidad de registros leídos.

---

## 7. Print y Visualización

`BPlusTree` implementa la vista `BPlusTree::View` y el método `tree_view()` (líneas 672–698), que satisface el concept `visual::MultiwayTreeView`:

```cpp
struct View {
    using Handle = const Page*;
    static constexpr std::string_view key_separator = "|";
    const BPlusTree* tree;

    Handle root() const { return &tree->m_root; }
    Storage<Handle> children(Handle page) const {
        Storage<Handle> kids;
        if (!page->is_leaf())
            for (Index i = 0; i <= page->size(); ++i)
                kids.push_back(page->child(i));
        return kids;
    }
    Bool valid(Handle page) const { return page && page->size() > 0; }
    void label(std::ostream& os, Handle page) const {
        for (Index i = 0; i < page->size(); ++i)
            os << (i ? key_separator : "") << page->entry(i).getValue();
    }
};
```

- **Formato de cada nodo**: caja Unicode con claves separadas por `|`, por ejemplo `┌──────────┐ / │ 10|20|30 │ / └──────────┘`.
- **Formas de imprimir**:
  1. `std::cout << tree;` → formato lineal `[(10,1),(20,2),...]` (`PrintableOp`).
  2. `tree.print_tree(std::cout, Layout::Vertical | Sideways | Cursor);` → renderizado gráfico Unicode con colores ANSI por nivel (`VisualOp` + `visualization.h`). Si el árbol vertical excede el ancho de la terminal (`fits()`), cae automáticamente a `Sideways`.
  3. `tree.visualize(std::cout);` → al cumplir `visual::HasTreeView`, despacha directamente a `print_tree(os)`.

---

## 8. Inserción en `Tui.cpp` (`BPlusTreeTab`)

En [`containers/visual/Tui.cpp`](../containers/visual/Tui.cpp) (líneas 579–635), `BPlusTree` se integra mediante la pestaña `BPlusTreeTab` que hereda de `ContainerTab`.

### 8.1 Estado inicial y registro
- **Contenedor interno**: `BPlusTreeOf<Int> m_tree;` (orden 4 por defecto).
- **Datos precargados**: inserta `{10, 20, 30, 40, 50, 60, 70, 80, 90}` con `m_next_ref++`, produciendo inmediatamente un árbol de varios niveles y múltiples hojas enlazadas.
- **Registro en `App::App()`** (línea 1303): se añade al grupo `[2] Árboles`:
  ```cpp
  trees.tabs.push_back(std::make_unique<BPlusTreeTab>());
  ```

### 8.2 Acciones interactivas (`actions()` y `run()`)

| Tecla | Etiqueta | Entrada esperada | Operación ejecutada |
| :---: | :--- | :--- | :--- |
| `a` | Insertar | Entero | `m_tree.insert(*v, m_next_ref++)` (informa si ya existía) |
| `d` | Eliminar | Entero | `m_tree.remove(*v)` |
| `f` | Buscar | Entero | `m_tree.contains(*v)` |
| `r` | Buscar rango | `min max` (ej. `20 60`) | `m_tree.range(*lo, *hi, callback)` y muestra las claves y el conteo en el panel de registro |
| `c` | Vaciar | *(ninguna)* | `m_tree.clear()` |

### 8.3 Renderizado (`render(Screen& s, Rect a)`)

```cpp
void render(Screen& s, Rect a) const override {
    if (m_tree.empty()) return empty_hint(s, a);
    Int x = a.x + s.text(a.x, a.y, "Hojas (" + std::to_string(m_tree.leaf_count()) + "): ", color::dim, a.w);
    Bool first = true;
    for (auto it = m_tree.begin(); it != m_tree.end() && x < a.x + a.w; ++it) {
        if (!first) x += s.text(x, a.y, " → ", color::frame, a.x + a.w - x);
        x += s.text(x, a.y, std::to_string((*it).getValue()), color::value, a.x + a.w - x);
        first = false;
    }
    draw_tree(s, {a.x, a.y + 2, a.w, a.h - 2}, m_tree.tree_view(), m_sx, m_sy);
}
```

1. En la primera línea (`a.y`) dibuja la **cadena de hojas enlazadas** (`Hojas (N): 10 → 20 → ...`) recorriendo `m_tree.begin()` hasta `m_tree.end()`.
2. Dos filas más abajo (`a.y + 2`) reutiliza el helper `draw_tree(...)`, que invoca `visual::detail::draw(m_tree.tree_view())` para obtener el `Canvas` y copiar sus celdas al `Screen` de la TUI respetando el desplazamiento `(m_sx, m_sy)` (scroll con flechas/`hjkl` dentro del panel).
