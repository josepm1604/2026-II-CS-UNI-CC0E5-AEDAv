# `BPlusTree` (árbol B+)

Código: `containers/trees/BPlusTree.h`. Traits en `containers/core/traits.h` (`BPlusTreeTraits`, `BPlusTreeTraitsConcept`). Alias: `BPlusTreeOf<T, Compare, Order>` en `containers/aliases.h`. Demo: `./main bplus`.

## 1. Qué es y en qué se diferencia del B*

| | `BTree` (B*) | `BPlusTree` |
|---|---|---|
| Dónde viven los valores | en todas las páginas | **solo en las hojas** |
| Nodos internos | claves con valor | solo **claves separadoras** (copias) |
| Hojas | independientes | **enlazadas en ambos sentidos** (`next`, `prev`) |
| Recorrer en orden | subir y bajar por el árbol (usa `parent`) | **seguir la cadena de hojas**, sin pila ni subir |
| Rangos | recorrido completo o repetir búsquedas | bajar una vez a la primera hoja y seguir `next` |
| Claves repetidas | permitidas | **únicas**: `insert` devuelve `false` si ya existe |

Es la estructura de los índices de las bases de datos: las búsquedas por rango (`BETWEEN`, `ORDER BY`) leen hojas contiguas.

## 2. Estructura

`BPlusNode<Traits>` es una sola clase para hojas e internos:

- `m_entries` (`std::vector<Node>`): en una hoja, las entradas `(clave, ref)`; en un interno, las claves separadoras (el `ref` queda en su valor por defecto). Llega a `capacity + 1` elementos un instante, justo antes de dividirse.
- `m_child` (`std::vector<std::unique_ptr<BPlusNode>>`): los `size() + 1` hijos de un interno; el nodo es dueño de su subárbol.
- `m_next`, `m_prev`: enlaces entre hojas (punteros no dueños; en la raíz y en los internos son `nullptr`).
- `m_capacity` (máximo de claves), `m_leaf` y `m_comp` (el comparador).

Con `capacity = Order` (máximo de claves por nodo) y `min_keys = capacity / 2`:

- Un nodo que no es la raíz tiene entre `min_keys` y `capacity` claves.
- Toda clave del subárbol `i` es menor que la separadora `i`, y toda clave del subárbol `i + 1` es mayor o igual. Al dividir, la separadora es exactamente la menor del subárbol derecho; después de eliminar puede quedar más baja, lo que no rompe la búsqueda. Para bajar por la clave `k` se toma el hijo `upper_bound(k)` (cuántas separadoras son `<= k`).
- Una raíz interna tiene al menos una clave; una raíz hoja puede estar vacía.
- Todas las hojas están a la misma altura.

## 3. Algoritmos

**Insertar** (`BPlusNode::insert`): baja hasta la hoja; si la clave existe devuelve `duplicate`. Inserta ordenado; si la hoja supera `capacity`, `split` deja `(n+1)/2` entradas en la izquierda, mueve el resto a una hoja nueva, la enlaza entre la hoja y su `next` y **sube una copia** de su primera clave (sin el `ref`). En un interno, `split` **sube** la clave del medio (`n/2`), que no queda en ningún hijo. El padre inserta la separadora y el hijo nuevo (`split_child`). Si se divide la raíz, `split_root` mueve su contenido a un hijo izquierdo nuevo y deja a la raíz con una sola separadora y dos hijos: el árbol gana un nivel. Con `Order >= 3` las dos mitades siempre cumplen el mínimo.

**Eliminar** (`remove`): borra de la hoja. Si un nodo baja de `min_keys`, el padre llama a `repair`:

1. pide una clave a la hermana izquierda si le sobra (`borrow_from_left`),
2. si no, a la derecha (`borrow_from_right`),
3. si no, se junta con una hermana (`merge`), que quita una clave y un hijo del padre.

Al pedir prestado de una hoja se actualiza la separadora del padre con la nueva primera clave. Al juntar dos hojas se actualiza la cadena (`next` de la izquierda, `prev` del que seguía). Si la raíz interna queda sin claves, `shrink_root` la reemplaza por su único hijo y el árbol pierde un nivel. Un nodo que no es la raíz y queda sin el mínimo devuelve `underflow` a su padre; la raíz no tiene mínimo.

**Buscar**: `leaf_for` baja por `upper_bound`; en la hoja `lower_bound` y se compara. `find` y `find_ref` devuelven `std::optional` (una copia, segura aunque otro hilo modifique el árbol).

**Rangos**: `lower_bound(x)` / `upper_bound(x)` bajan una vez a la hoja de `x` y devuelven un iterador; si la posición cae al final de la hoja, pasan a la primera clave de la hoja siguiente. `range(low, high, f)` llama a `f(nodo)` con cada elemento de `low` a `high` (inclusive) **con el mutex tomado** y devuelve cuántos visitó; si `low` va después de `high` devuelve 0 sin recorrer nada.

Costos: búsqueda, inserción y eliminación `O(log n)`; un rango con `k` resultados, `O(log n + k)`.

## 4. Iterador

`BPlusIterator<Node, Reverse>` guarda solo `(hoja, índice)`; avanza por `next` (o `prev` en el inverso). No hay pila ni estructuras adicionales. `begin()`/`end()`/`rbegin()`/`rend()` son plantillas con `this Self&`: devuelven iteradores constantes si el árbol lo es. El resto de los recorridos (`call`, `rcall`, `FirstThat`, `RFirstThat`) vienen de los mixins; `ApplyFunction` la define el propio árbol (ver más abajo).

Modificar el árbol mientras se itera sin el mutex es incorrecto: use `call`, `FirstThat`, `ApplyFunction` o `range`, que lo toman.

## 5. Concurrencia

`BPlusTree` hereda `LockableOp` (mutex recursivo). Toman el mutex todas las operaciones públicas (`insert`, `remove`, `find`, `contains`, `size`, `range`, `validate`...) y los recorridos de los mixins. No lo toman `begin`, `end`, `lower_bound` y `upper_bound`, que devuelven iteradores. La demo (`TestBPlusRace`) comprueba inserciones disjuntas, `insert` disputado (un solo ganador por clave) y escritores con lectores recorriendo.

## 6. Persistencia y archivos

- `operator<<` / `operator>>` con el formato `[(clave,ref),...]` (mixins `PrintableOp`/`ReadableOp`). Al leer se reinserta, así que la forma del árbol puede cambiar pero no su contenido. Si el texto es inválido, el árbol no cambia.
- `save(path)` / `load(path)`: el mismo formato en un archivo.
- `save_records(path)` / `load_records(path)`: una línea `id valor` (ver `21_archivos_containers.md`).
- La copia (`BPlusTree(const BPlusTree&)`) es profunda y reconstruye los enlaces entre hojas; el move es `noexcept`.

## 7. Visualización

`print_tree(os)` dibuja el árbol (vista `View`: cada nodo es una caja con sus claves separadas por `|`). `leaf_count()` cuenta las hojas recorriendo la cadena.

## 8. Comprobación

`validate()` revisa: orden estricto de las claves, cotas de cada subárbol, mínimo y máximo por nodo, altura uniforme de las hojas, enlaces `prev`/`next` consistentes y que el total de hojas coincida con `size()`. La demo la usa tras operaciones aleatorias contra un `std::map` (órdenes 3, 4 y 7).

## 9. Uso

```cpp
BPlusTreeOf<int> index;
index.insert(10, 100);
index.insert(20, 200);
auto ref = index.find_ref(10);              // std::optional<Ref>
index.range(5, 15, [](const auto& node) { std::cout << node << '\n'; });
index.save("indice.txt");
```

## 10. Traits, concepts y mixins

### Traits (`BPlusTreeTraits`)

```cpp
template <typename T, typename Comparator = std::less<T>, std::size_t Order = 4, typename R = Ref>
    requires ComparatorFor<Comparator, T> && (Order >= 3)
struct BPlusTreeTraits {
    using value_type = T;   using ref_type = R;   using Compare = Comparator;
    using Node = GeneralNode<T, R>;                // lo que ve el usuario al recorrer
    using Index = std::ptrdiff_t;                  // con signo: se recorre hacia atrás
    using Page = BPlusNode<BPlusTreeTraits>;       // el nodo del árbol
    using ForwardIterator = BPlusIterator<Page, false>;       // y los tres restantes,
    using BackwardIterator = BPlusIterator<Page, true>;       // constantes y no constantes
    static constexpr Index order = Order;
};
```

Los traits son la única parte que el árbol conoce de sus tipos: cambiar la clave, el comparador, el orden o el nodo es cambiar el traits, sin tocar `BPlusTree`.

### Concepts

| Concept | Dónde | Qué exige |
|---|---|---|
| `ComparatorFor<Comp, T>` | `traits.h` | `std::strict_weak_order<Comp, T, T>` |
| `BPlusTreeTraitsConcept` | `traits.h` | iteradores adelante y atrás, `Compare` válido, `ref_type`, `Index`, `Page` y `order >= 3` |
| `BPlusPageConcept` | `BPlusTree.h` | el nodo sabe `insert`/`remove` (devolviendo `BPlusStatus`), `search`, `seek`, `split_root`, `shrink_root`, `reset`, `swap`, construirse con `(capacidad, hoja)` y copiarse |
| `OptionalLookup` | `traits.h` | `find` y `find_ref` devuelven `std::optional` (copias) |
| `RangeQueryable` | `traits.h` | `lower_bound`, `upper_bound` y `range(low, high, f)` |
| `NothrowMovable` | `traits.h` | mover e intercambiar no lanza |

`BPlusTree` declara `requires BPlusTreeTraitsConcept<Traits> && BPlusPageConcept<typename Traits::Page>`: si se le pasa un traits o un nodo incompleto, el error aparece en la declaración y no dentro de una plantilla. La demo comprueba al compilar `static_assert(NothrowMovable<BPlusTreeOf<TX>> && OptionalLookup<...> && RangeQueryable<...>)`.

### Mixins (`Ops`)

Por defecto `Ops = SearchTraversalOps`: `LockableOp` (el mutex), `CallOp`, `RCallOp`, `FirstThatOp`, `RFirstThatOp`, `PrintableOp`, `ReadableOp`, `VisualOp` y `FileOp`. Se omite `ApplyFunctionOp` porque `ApplyFunction` necesita volver a calcular las separadoras:

```cpp
index.ApplyFunction([](auto& node) { node.value() += 1; });   // cambia las claves
```

Aplica la función a cada entrada con el mutex tomado y luego reescribe cada separadora como la menor clave de su subárbol derecho. La función puede cambiar la clave **siempre que no altere el orden relativo** (sumar una constante, por ejemplo); si lo altera, `validate()` lo detecta.

## 11. Concurrencia en detalle

- **Un solo mutex recursivo** (`LockableOp::m_mutex`) por árbol. Es recursivo para que una función pasada a `call` o `range` pueda volver a usar el mismo árbol.
- **Con el mutex:** `insert`, `push_back`, `remove`, `find`, `find_ref`, `contains`, `clear`, `size`, `empty`, `height`, `leaf_count`, `range`, `ApplyFunction`, `validate`, `print_tree` y todos los recorridos de los mixins.
- **Sin el mutex:** `begin`, `end`, `rbegin`, `rend`, `lower_bound`, `upper_bound`, porque devuelven iteradores que viven más que la llamada. Para leer mientras otros hilos escriben, usar `range`, `call` o `find`.
- **Copias seguras:** `find` y `find_ref` devuelven `std::optional` con una copia, así que el resultado sigue siendo válido aunque otro hilo borre la clave.
- **Copia y `swap`:** la copia toma el mutex del origen; `swap` toma los dos con `std::scoped_lock` (sin interbloqueo). El mutex no se copia: cada árbol conserva el suyo.
- **Qué prueba la demo** (`TestBPlusRace`, `DemoRaceCondition`): 5 hilos insertando 50 000 claves disjuntas sin perder ninguna; `insert` disputado sobre las mismas claves con exactamente un ganador por clave (`insert` devuelve `false` al resto); y escritores (`insert`/`remove`) con dos lectores que recorren con `call` y `range` sin ver nunca claves desordenadas; al final se llama a `validate()`.
