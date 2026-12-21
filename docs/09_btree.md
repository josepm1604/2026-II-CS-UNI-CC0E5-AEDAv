# `BTree` y el caso 2-3 Tree

Documento de diseño: cómo funciona un B-Tree, cómo se especializa a un árbol 2-3, y cómo se construiría en este proyecto con **traits**, **iteradores** y reutilizando lo que ya existe (`GeneralNode`, `GeneralIterator`, `TraversalOps`, `Vector`, `HashTable`).

> Los fragmentos de código son un boceto de diseño (no están compilados). Siguen las convenciones de `binarytree.h`, `avl.h` y `merkletree.h`.

> **Simulador interactivo:** [Abrir el simulador de B-Tree / 2-3 Tree](https://claude.ai/artifact/N1epUzJnDaXeugnVLxXZPR) para insertar, borrar y buscar claves paso a paso, con escenarios guiados (split, rotación, fusión, cascadas, orden 5). Conviene usarlo junto con las secciones 3 y 4.

---

## 1. Qué es un B-Tree

Un árbol de búsqueda **multicamino y perfectamente balanceado**. A diferencia del BST/AVL (1 clave, 2 hijos por nodo), cada nodo guarda varias claves ordenadas y tiene una más de hijos.

Se define por su **orden `m`** (convención de Knuth = máximo de hijos):

| Propiedad | Fórmula | `m = 3` (2-3 Tree) | `m = 5` |
|---|---|---|---|
| Máx. hijos por nodo | `m` | 3 | 5 |
| Máx. claves por nodo | `m - 1` | 2 | 4 |
| Mín. hijos (nodo interno no raíz) | `⌈m/2⌉` | 2 | 3 |
| Mín. claves (nodo no raíz) | `⌈m/2⌉ - 1` | 1 | 2 |
| Raíz | mín. 1 clave (o árbol vacío) | 1 | 1 |

Invariantes:

1. Las claves de cada nodo están ordenadas: `k0 < k1 < ... `.
2. Un nodo interno con `n` claves tiene exactamente `n + 1` hijos; el hijo `i` contiene claves entre `k(i-1)` y `k(i)`.
3. **Todas las hojas están a la misma profundidad.** Esto es lo que lo hace balanceado *sin rotaciones de altura* como en AVL: el árbol solo crece o decrece **por la raíz**.
4. Todo nodo salvo la raíz respeta el mínimo de claves.

Altura: `O(log_m n)`. Búsqueda: `O(log_m n)` nodos visitados × `O(log m)` por nodo (búsqueda binaria) o `O(m)` (lineal; para `m` chico da igual).

```mermaid
flowchart TD
    R["[ 30 | 50 ]"] --> A["[ 10 | 20 ]"]
    R --> B["[ 40 ]"]
    R --> C["[ 60 | 70 ]"]
```

(2-3 Tree con 7 claves insertadas en orden 10..70 con rotación antes del split; todas las hojas a profundidad 1. Con split puro las mismas claves ocupan 3 niveles, ver sección 3.)

---

## 2. El caso especial: 2-3 Tree (`m = 3`)

Cada nodo es:

- **2-nodo**: 1 clave, 2 hijos (como un BST normal), o
- **3-nodo**: 2 claves, 3 hijos (izquierdo `< k0`, medio entre `k0` y `k1`, derecho `> k1`).

Un nodo temporalmente puede tener **3 claves y 4 hijos** (overflow) durante la inserción, y **0 claves** (underflow) durante el borrado. Esos estados transitorios se resuelven *dentro de la misma operación* con `split` / `rotate` / `merge`.

Buscar `x` en un nodo:

```
si x == k0           -> encontrado
si x <  k0           -> bajar al hijo 0
si hay k1:
    si x == k1       -> encontrado
    si x <  k1       -> bajar al hijo 1
    si no            -> bajar al hijo 2
si no                -> bajar al hijo 1
```

En código genérico es un solo `lower_bound` sobre las claves del nodo; el índice devuelto es a la vez la posición de la clave y el índice del hijo por el que bajar.

---

## 3. Inserción

Siempre se inserta **en una hoja**. Si se desborda, primero se intenta **rotar** una clave a un hermano con espacio; solo si no se puede, se **divide hacia arriba**.

1. Bajar buscando la hoja donde caería la clave (si es `insert_unique` y ya existe, abortar).
2. Insertar la clave ordenada en la hoja.
3. Mientras el nodo tenga `m` claves (overflow):
   1. **Rotación:** si tiene padre y un hermano adyacente con menos de `m - 1` claves (se prueba el izquierdo y luego el derecho), el separador del padre baja a ese hermano y la clave extrema del nodo sube al padre. Si el nodo es interno, su hijo extremo también pasa al hermano. **Termina**: el árbol no cambia de forma.
   2. **Split:** si ningún hermano tiene espacio, o el nodo es la raíz:
      1. `mid = (m - 1) / 2` (para `m = 3`, `mid = 1`, la del medio).
      2. Crear un nodo hermano derecho con las claves/hijos a la derecha de `mid`.
      3. El nodo actual conserva las claves a la izquierda de `mid`.
      4. La clave `mid` **sube** al padre, insertada en la posición del nodo, con el hermano nuevo como hijo a su derecha.
      5. Repetir con el padre.
4. Si se divide la raíz: se crea una nueva raíz con la clave `mid` y dos hijos. **Única forma en que crece la altura.**

### Ejemplo: insertar 10, 20, 30, 40, 50, 60, 70

```
ins 10, 20:        [10 20]

ins 30:            [10 20 30]   overflow -> sube 20, nueva raíz
                      [20]
                     /    \
                  [10]    [30]

ins 40:               [20]
                     /    \
                  [10]    [30 40]

ins 50:            [30 40 50] overflow; el hermano izquierdo [10] tiene espacio
                   -> rotación: 20 baja al hermano, 30 sube al padre
                      [30]
                     /    \
                [10 20]   [40 50]

ins 60:            [40 50 60] overflow; [10 20] está lleno y no hay hermano derecho
                   -> split: sube 50 al padre
                      [30 50]
                     /   |   \
              [10 20]  [40]  [60]

ins 70:               [30 50]
                     /   |   \
              [10 20]  [40]  [60 70]
```

Sin la rotación, estas mismas 7 claves terminarían en 3 niveles (`[40]` / `[20] [60]` / cuatro hojas de una clave): cada split deja hojas a medio llenar y el siguiente desborde se propaga hasta la raíz. Con rotación, la altura recién crece al insertar 90 (9 claves).

Costo: la rotación es `O(m)` (mover una clave por el padre) y termina la operación; los splits siguen siendo `O(log n)` en el peor caso y amortizado `O(1)` por inserción. A cambio de mirar hasta dos hermanos por desborde, los nodos quedan más llenos y el árbol crece más tarde. Es la idea del B\*-tree, sin su split 2→3.

Pruébalo en el [simulador](https://claude.ai/artifact/N1epUzJnDaXeugnVLxXZPR): escenarios «Primer split», «Rotar antes de dividir» y «La altura crece por la raíz».

---

## 4. Borrado

Es la operación difícil. Se reduce **siempre a borrar en una hoja**.

### 4.1 Paso 1: llevar la clave a una hoja

- Si la clave está en una **hoja**: se quita directamente.
- Si está en un **nodo interno**: se reemplaza por su **predecesor** (la mayor clave del subárbol izquierdo, siempre en una hoja) o su **sucesor** (la menor del derecho), y se borra *esa* clave de la hoja. Es el mismo truco que `BinaryTree::replacement()` / `unlink()` (en `binarytree.h` el reemplazo es el mínimo del subárbol derecho, y `AVLTree` lo sobrescribe según el balance).

### 4.2 Paso 2: arreglar el underflow (`fix_underflow`)

Si la hoja queda con menos de `⌈m/2⌉ - 1` claves (en 2-3: **0 claves**), con `p` el padre y `s` un hermano adyacente:

| Caso | Condición | Acción |
|---|---|---|
| **A. Rotación (préstamo)** | un hermano tiene **más** del mínimo | La clave separadora de `p` baja al nodo; la clave extrema del hermano sube a `p` (y, si es interno, su hijo extremo pasa al nodo). El árbol no cambia de forma. Termina. |
| **B. Fusión (merge)** | los hermanos tienen **exactamente** el mínimo | El nodo + la clave separadora de `p` + el hermano se funden en un solo nodo; `p` pierde una clave y un hijo. Si `p` hace underflow, se repite con `p`. |
| **C. Raíz vacía** | tras una fusión la raíz queda con 0 claves | El único hijo pasa a ser la nueva raíz. **Única forma en que decrece la altura.** |

Prioridad: primero intentar rotación (hermano izquierdo, luego derecho); solo si ninguno puede prestar, fusionar.

### Ejemplo: insertar 10, 20, ..., 90 y luego borrar

Con rotación en la inserción, las 9 claves en orden ascendente dan este árbol de 3 niveles:

```
              [60]
            /      \
        [30]        [80]
        /  \        /  \
   [10 20] [40 50] [70] [90]
```

**Borrar 90 (merge en cascada, la altura baja):**

```
hoja [90] queda vacía; hermano [70] solo tiene 1 clave -> no presta
merge: [] + 80 + [70]  ->  [70 80]; el padre [80] queda vacío (underflow)
padre vacío; su hermano [30] tiene 1 clave -> no presta
merge: [] + 60 + [30]  ->  [30 60] con hijos [10 20] [40 50] [70 80]
raíz vacía -> el hijo es la nueva raíz

            [30 60]
           /   |   \
    [10 20] [40 50] [70 80]
```

**Borrar 30 (clave interna -> predecesor):**

```
predecesor de 30 = 20 (máx. de [10 20]); 20 sube a la raíz, se quita de la hoja

            [20 60]
           /   |   \
        [10] [40 50] [70 80]
```

**Borrar 10 (rotación):**

```
hoja [10] vacía; hermano derecho [40 50] tiene 2 claves -> presta:
20 baja a la hoja, 40 sube al padre.

            [40 60]
           /   |   \
        [20]  [50]  [70 80]
```

Pruébalo en el [simulador](https://claude.ai/artifact/N1epUzJnDaXeugnVLxXZPR): escenarios «Rotación», «Fusión que baja la altura», «Clave interna y predecesor» y «Cascada de fusiones».

---

## 5. Cómo hacerlo en este proyecto

### 5.1 Mapa de reutilización

```mermaid
classDiagram
    class GeneralNode~T,R~ {
        T m_value
        R m_ref
    }
    class BTreeNode~T,R,M~ {
        Vector~GeneralNode~ m_entries
        Vector~BTreeNode*~ m_pChild
        BTreeNode* m_pParent
        is_leaf()
    }
    class BTreeIterator~Node,Reverse~ {
        Node* m_ptr
        size_t m_index
        operator++()
    }
    class GeneralIterator~Derived,T~
    class BTree~Traits,Ops~ {
        Node* m_root
        size_t m_size
        insert, insert_unique, remove
        find, find_ref, contains, operator[]
        #split() #rotate_overflow() #borrow() #merge()
        #fix_overflow() #fix_underflow()
    }
    class TraversalOps~...~
    GeneralNode <.. BTreeNode : "entradas (clave,ref)"
    GeneralIterator <|-- BTreeIterator
    TraversalOps <|-- BTree
    BTreeNode <.. BTree
    BTreeIterator <.. BTree : "Traits::ForwardIterator"
```

Qué se reutiliza tal cual y qué hay que tocar:

| Pieza existente | Uso en el BTree | ¿Cambio? |
|---|---|---|
| `GeneralNode<T, R>` | Cada **entrada** (clave + ref) de un nodo. Así `operator<<`/`>>` y `getValue()/getRef()` ya funcionan. | No |
| `Vector<VectorTraits<T>>` | Almacén de entradas y de punteros a hijos dentro de un nodo. | **Sí:** agregar `insert(pos, value, ref)` y `erase(pos)` (hoy solo hay `push_back`/`pop_back`). Es útil para todo el proyecto. |
| `GeneralIterator` (CRTP) | Base del iterador del BTree. | Menor (ver 5.4) |
| `TraversalOps` (`CallOp`, `FirstThatOp`, `PrintableOp`, `VisualOp`, `LockableOp`…) | Se hereda `SearchTraversalOps` igual que `BinaryTree`: `call`, `rcall`, `FirstThat`, `<<`, `>>` y el mutex salen gratis si hay `begin()/end()/rbegin()/rend()`. | No |
| `Traits` (`traits.h`) | Nuevo `BTreeTraits` con el mismo patrón que `BinaryTreeTraits`. | Agregar |
| `aliases.h` | `BTree23<T>`, `BTree<T, M>`. | Agregar |
| `HashTable<Key, Value>` | Hoy fija `AVLTree` como `Tree`. Con un parámetro de plantilla `Tree` más, acepta el BTree sin tocar nada más (usa `insert_unique`, `find_ref`, `remove`, `contains`, `operator[]`, `begin/end/rbegin/rend`, `print_tree`, `PreOrder`). | Opcional |
| `visualization.h` | `TreeView` asume 2 hijos (`child(h, bool)`). | Generalizar a `child(h, i)` + `child_count(h)`, o dar al BTree su propio `View` |
| `destroy` / `clone` (`binarytreeiterator.h`) | Asumen `m_pChild[0..1]`. | Reescribir con un `for` sobre los hijos, o definir `destroy`/clone propios en `BTreeNode` |

### 5.2 Traits

```cpp
template <typename T, std::size_t Order, typename R> class BTreeNode;
template <typename Node, bool Reverse> class BTreeIterator;

template <typename T, typename Comparator = std::less<T>, std::size_t M = 3, typename R = Ref>
struct BTreeTraits {
    static_assert(M >= 3, "el orden minimo de un B-Tree es 3");

    using value_type = T;
    using ref_type = R;
    using Node = BTreeNode<T, M, R>;
    using Compare = Comparator;

    static constexpr std::size_t order = M;
    static constexpr std::size_t max_keys = M - 1;
    static constexpr std::size_t min_keys = (M + 1) / 2 - 1;

    using ForwardIterator = BTreeIterator<const Node, false>;
    using BackwardIterator = BTreeIterator<const Node, true>;
};
```

En `aliases.h`:

```cpp
template <typename T, std::size_t M = 3, typename Compare = std::less<T>>
using BTreeOf = BTree<BTreeTraits<T, Compare, M>>;

template <typename T, typename Compare = std::less<T>>
using TwoThreeTree = BTree<BTreeTraits<T, Compare, 3>>;
```

Todo lo específico del 2-3 queda en un solo número (`M = 3`): `max_keys = 2`, `min_keys = 1`. Los algoritmos de la sección 3 y 4 se escriben una vez para `M` genérico, por eso **no hace falta una clase aparte para el 2-3 Tree**, es una instancia.

### 5.3 Nodo

Se reutiliza `GeneralNode` para cada entrada y `Vector` para los arreglos. Las claves se guardan junto a su `ref`, igual que en `BinaryTreeNode`.

```cpp
template <typename T, std::size_t M, typename R>
class BTreeNode {
public:
    using Entry = GeneralNode<T, R>;
    using NodePtr = BTreeNode*;

    Vector<VectorTraits<T>> m_entries;
    Vector<VectorTraits<NodePtr>> m_pChild;
    NodePtr m_pParent = nullptr;

    bool is_leaf() const { return m_pChild.empty(); }
    bool overflow() const { return m_entries.size() == M; }
    bool underflow(std::size_t min_keys) const { return m_entries.size() < min_keys; }
};
```

Detalle: `Vector<VectorTraits<T>>` guarda `GeneralNode<T, Ref>`, es decir ya es "arreglo de `(clave, ref)`". Para los hijos se usa `Vector<VectorTraits<NodePtr>>` (el `ref` queda sin uso). Si se prefiere evitar el `new[]`/crecimiento dinámico, la alternativa es `std::array<Entry, M>` + contador, ya que el tamaño máximo es conocido en tiempo de compilación (`M` claves, `M + 1` hijos para el overflow transitorio); es más rápido pero reutiliza menos.

### 5.4 Iterador

Recorrido **in-order** (claves ordenadas) sin pila ni recursión, usando `m_pParent` — el mismo enfoque que `TraversalPolicy<InOrder>` en `binarytreeiterator.h`. El estado es `(nodo, índice de clave)`.

```cpp
template <typename Node, bool Reverse>
class BTreeIterator : public GeneralIterator<BTreeIterator<Node, Reverse>, Node> {
    using Parent = GeneralIterator<BTreeIterator, Node>;
    std::size_t m_index = 0;

    static Node* leftmost(Node* n)  { while (!n->is_leaf()) n = n->m_pChild[0]; return n; }
    static Node* rightmost(Node* n) { while (!n->is_leaf()) n = n->m_pChild[n->m_pChild.size() - 1]; return n; }

public:
    explicit BTreeIterator(Node* root = nullptr) : Parent(root ? (Reverse ? rightmost(root) : leftmost(root)) : nullptr) {
        if (Reverse && Parent::m_ptr) m_index = Parent::m_ptr->m_entries.size() - 1;
    }

    const auto& operator*() const { return Parent::m_ptr->m_entries[m_index]; }
    const auto* operator->() const { return &**this; }

    friend bool operator==(const BTreeIterator& a, const BTreeIterator& b) {
        return a.m_ptr == b.m_ptr && a.m_index == b.m_index;
    }

    BTreeIterator& operator++();
};
```

Lógica de `operator++` (forward; el reverso es simétrico):

```
si el nodo actual NO es hoja:
    # tras la clave i, la siguiente está en el mínimo del hijo i+1
    nodo = leftmost(hijo[i+1]);  i = 0
si no (hoja):
    si i + 1 < nº de claves del nodo:  i++
    si no:
        # subir hasta un ancestro donde vinimos de un hijo que NO es el último
        mientras nodo tiene padre y nodo es el último hijo:  nodo = padre
        si no hay padre -> end (nodo = nullptr)
        si no: i = índice del hijo del que venimos; nodo = padre
```

Diferencias respecto al `BinaryTreeIterator` que conviene conocer:

1. `GeneralIterator::operator*` devuelve `*m_ptr` (el nodo); aquí se **oculta** para devolver la entrada `(clave, ref)`. Es lo que ya espera `HashTable::basic_const_iterator` (`m_it->getValue()`, `m_it->getRef()`).
2. `GeneralIterator::operator==` compara solo `m_ptr`; con un nodo de varias claves hay que comparar también el índice (se redefine el `friend`). `end()` sigue siendo `nullptr` con índice 0, así que el uso en `for (auto& e : tree)` y en `std::find_if` (que usa `LockedTraversal::run`) funciona igual.
3. `m_index` es un miembro extra: `GeneralIterator` es un CRTP mínimo, basta agregarlo en la clase derivada.

Con `begin()/end()/rbegin()/rend()` definidos en el `BTree` (como en `BinaryTreeBase`), `call`, `rcall`, `FirstThat`, `RFirstThat` y los operadores `<<`/`>>` de `SearchTraversalOps` funcionan sin escribir nada más.

### 5.5 Clase `BTree`

Misma forma que `BinaryTree`: hereda `Ops` (mutex + algoritmos), tiene `m_root`, `m_size`, `m_comp`, y las mismas operaciones públicas para ser intercambiable (en particular dentro de `HashTable`).

```cpp
template <typename Traits, typename Ops = SearchTraversalOps>
class BTree : public Ops {
public:
    using value_type = typename Traits::value_type;
    using ref_type = typename Traits::ref_type;
    using Node = typename Traits::Node;
    using NodePtr = Node*;
    using Compare = typename Traits::Compare;
    using ForwardIterator = typename Traits::ForwardIterator;
    using BackwardIterator = typename Traits::BackwardIterator;

private:
    NodePtr m_root = nullptr;
    std::size_t m_size = 0;
    Compare m_comp;

    std::size_t lower_bound(const Node& n, const value_type& v) const;

    std::pair<NodePtr, std::size_t> find_slot(const value_type& v) const;

    std::pair<NodePtr, bool> internal_insert(const value_type& v, const ref_type& r, bool unique);

    void fix_overflow(NodePtr node);
    void fix_underflow(NodePtr node);
    void split(NodePtr node);
    bool rotate_overflow(NodePtr node);
    bool borrow(NodePtr node, bool from_right);
    void merge(NodePtr parent, std::size_t left_index);

public:
    void insert(const value_type& v, const ref_type& r);
    std::pair<value_type*, bool> insert_unique(const value_type& v, const ref_type& r);
    bool remove(const value_type& v);
    template <typename Self> auto find(this Self& self, const value_type& v);
    template <typename Self> auto find_ref(this Self& self, const value_type& v);
    ref_type& operator[](const value_type& v);
    bool contains(const value_type& v) const;
    void push_back(const value_type& v, const ref_type& r) { insert(v, r); }
    std::size_t size() const;
    void clear();

    ForwardIterator begin() const { return ForwardIterator(m_root); }
    ForwardIterator end() const { return ForwardIterator(nullptr); }
    BackwardIterator rbegin() const { return BackwardIterator(m_root); }
    BackwardIterator rend() const { return BackwardIterator(nullptr); }
};
```

Piezas clave:

**`find_slot`**: baja desde la raíz con `lower_bound`; si la clave en el índice es equivalente, devuelve `(nodo, índice)`; si el nodo es hoja y no está, devuelve `(nullptr, 0)`. `equivalent(a, b) = !comp(a,b) && !comp(b,a)`, como en `BinaryTree`.

**`internal_insert`** (idéntico en estructura al de `BinaryTree`, solo cambia el descenso):

```cpp
NodePtr node = m_root;
if (!node) m_root = node = new Node;
while (!node->is_leaf()) {
    auto i = lower_bound(*node, v);
    if (unique && i < node->m_entries.size() && equivalent(v, node->m_entries[i].getValue()))
        return {node, false};
    node = node->m_pChild[i];
}
auto i = lower_bound(*node, v);
if (unique && i < node->m_entries.size() && equivalent(v, node->m_entries[i].getValue()))
    return {node, false};
node->m_entries.insert(i, v, r);
++m_size;
fix_overflow(node);
```

(El puntero devuelto por `insert_unique` debe apuntar a la entrada **antes** de `fix_overflow`, o recalcularse después, porque un split o una rotación pueden mover la entrada a otro nodo. Alternativa: devolver el valor tras buscarlo de nuevo con `find_slot`.)

**`fix_overflow(node)`** — equivale al `after_insert` virtual de `AVLTree`:

```cpp
while (node->overflow()) {
    if (rotate_overflow(node)) return;
    split(node);
    node = node->m_pParent;
}
```

`rotate_overflow(node)` devuelve `false` si `node` es la raíz o ningún hermano adyacente tiene menos de `Traits::max_keys` claves. Si no, prueba el hermano izquierdo y luego el derecho: el separador del padre baja al hermano, la clave extrema de `node` sube al padre y, si `node` es interno, su hijo extremo pasa al hermano (actualizando su `m_pParent`). Es el espejo de `borrow`: `borrow` trae una clave a un nodo con poco, `rotate_overflow` la manda a un hermano con espacio.

`split` crea el hermano, mueve la mitad derecha (entradas e hijos, actualizando `m_pParent` de los hijos movidos), sube la clave `mid` al padre (o crea nueva raíz si no hay), y deja al hermano como hijo `i + 1` del padre.

**`remove`**:

```cpp
auto [node, i] = find_slot(v);
if (!node) return false;
if (!node->is_leaf()) {
    NodePtr leaf = extreme_leaf(node->m_pChild[i], /*rightmost=*/true);
    node->m_entries[i] = leaf->m_entries[leaf->m_entries.size() - 1];
    node = leaf;
    i = node->m_entries.size() - 1;
}
node->m_entries.erase(i);
--m_size;
fix_underflow(node);
return true;
```

**`fix_underflow(node)`**:

```cpp
while (node != m_root && node->underflow(Traits::min_keys)) {
    NodePtr parent = node->m_pParent;
    std::size_t idx = child_index(parent, node);
    if (idx > 0 && borrow(node, /*from_right=*/false)) return;
    if (idx + 1 < parent->m_pChild.size() && borrow(node, /*from_right=*/true)) return;
    merge(parent, idx > 0 ? idx - 1 : idx);
    node = parent;
}
if (m_root->m_entries.empty()) {
    NodePtr old = std::exchange(m_root, m_root->is_leaf() ? nullptr : m_root->m_pChild[0]);
    if (m_root) m_root->m_pParent = nullptr;
    delete old;
}
```

`borrow` es la rotación (sección 4.2-A); `merge(parent, k)` funde `hijo[k]` + `entrada[k]` del padre + `hijo[k+1]` en `hijo[k]` y borra `hijo[k+1]`. Aquí `borrow` y `merge` cumplen el papel de `rotate` / `redistribute` en `AVLTree`.

**Destrucción / copia:** `clear()` y el constructor de copia se hacen con un `destroy`/`clone` recursivo sobre `m_pChild` (ver tabla 5.1), manteniendo `std::lock_guard` en las operaciones públicas igual que `BinaryTree`.

### 5.6 Visualización

`VisualOp::print_tree` exige un `tree_view()` con el concepto `TreeView` (`root`, `child(h, bool)`, `valid`, `label`, `height`). Dos caminos:

- **Barato:** dar al `BTree` un `tree_view()` propio y generalizar `visualization.h` para que `child(h, i)` y un `child_count(h)` reemplacen el `bool`. `label()` imprime las claves del nodo: `[20 | 40]`.
- **Más barato aún:** un `print_tree` propio en `BTree` (recorrido recursivo con indentación). Sirve para depurar y para la demo; se puede dejar la integración con `VisualOp` para después.

### 5.7 Integración con `HashTable`

`HashTable` solo usa la interfaz pública del árbol. Basta hacer el tipo de árbol un parámetro:

```cpp
template <typename Key, typename Value,
          typename Tree = AVLTree<AVLTraits<Key, std::less<Key>, Value>>>
class HashTable;

using BTreeTable = HashTable<std::string, int, BTree<BTreeTraits<std::string, std::less<std::string>, 3, int>>>;
```

Con `basic_const_iterator` ya desreferenciando `m_it->getValue()` / `getRef()`, el iterador del BTree (que devuelve la entrada `GeneralNode`) encaja sin cambios. Único pendiente: `PreOrder()` y `print_tree` del `HashTable` deben existir en el `BTree` (o hacerse `requires`).

---

## 6. Pruebas mínimas recomendadas

Un `check_invariants()` privado (llamado desde las demos o un `assert`) es lo único imprescindible:

1. Todas las hojas a la misma profundidad.
2. `claves ≤ M - 1` en todo nodo; `claves ≥ min_keys` salvo en la raíz.
3. `hijos == claves + 1` en nodos internos; `m_pParent` de cada hijo apunta a su padre real.
4. El recorrido in-order es estrictamente creciente y tiene `size()` elementos.

Casos: insertar 1..N ascendente, descendente y aleatorio; borrar todo en distintos órdenes; verificar que tras cada operación se cumplen las invariantes, y que `begin()→end()` produce lo mismo que un `std::set` de referencia.

---

## 7. Resumen de decisiones

| Decisión | Elección | Motivo |
|---|---|---|
| 2-3 Tree | `BTree` con `M = 3`, no una clase aparte | Los algoritmos son los mismos; solo cambia un número en el trait |
| Padre | Puntero `m_pParent` en cada nodo | Permite iteradores sin pila (como `BinaryTreeIterator`) y subir en el split/merge; costo: actualizar `m_pParent` al mover hijos |
| Almacén del nodo | `Vector` de `GeneralNode` | Reutiliza código existente; requiere `insert`/`erase` en `Vector` |
| Overflow | Rotar con un hermano con espacio antes de dividir | Pospone el split y el crecimiento de altura y deja los nodos más llenos; costo: mirar hasta dos hermanos por desborde |
| Resolución de overflow/underflow | Métodos `fix_overflow` / `fix_underflow` | Análogos a los hooks `after_insert` / `after_remove` de `AVLTree` |
| Interfaz pública | Idéntica a `BinaryTree` | Intercambiable en `HashTable` y reutiliza `TraversalOps` |
