# Merkle AVL: un diccionario autenticado reutilizando `AVLTree`

Archivos que se reutilizan: `containers/trees/avl.h` (`AVLTree`, `AVLNode`, `Balance`), `containers/trees/binarytree.h`, `containers/core/GeneralNode.h`, `containers/trees/binarytreeiterator.h`, `containers/core/traversalops.h`, `containers/core/visualization.h`, `containers/core/traits.h`.

Archivo propuesto: `containers/merkleavl.h`.

Este documento explica qué es un Merkle AVL, en qué se diferencia del `MerkleTree` de `06_merkle_tree.md` y del `AVLTree` que ya existe, y cómo implementarlo **heredando** el AVL y enganchándose a sus puntos de extensión (`after_insert`, `after_remove`, y un gancho nuevo `after_rotate`).

El diseño fue probado con un prototipo (ver sección 7): 20 000 operaciones aleatorias de inserción, actualización y borrado, comprobando después de cada una que todos los hashes son correctos, que las pruebas de inclusión verifican y que una prueba alterada se rechaza. El prototipo corrió sin errores bajo AddressSanitizer y UBSan.

---

## 1. ¿Qué es un Merkle AVL?

Es un **AVL ordenado por clave** donde **cada nodo, además de su clave y su valor, guarda un hash** que resume todo su subárbol:

```
hash(nodo) = H( clave || valor || hash(hijo izq) || hash(hijo der) )
```

- Si un hijo no existe, su hash es un valor fijo (`0`).
- El hash de la **raíz** resume el diccionario completo: todas las claves, todos los valores y hasta la forma del árbol.

```
                   (eva,30)  h = H(eva,30,hL,hR)
                  /                      \
        (ana,20)                          (luis,25)
   h = H(ana,20,0,0)                  h = H(luis,25,0,0)
```

Cambiar un solo valor (`eva: 30 → 31`) cambia el hash de `eva`, que es la raíz. Cambiar `ana` cambia el hash de `ana` y el de `eva` (su padre). Basta comparar **una raíz** para saber si dos diccionarios son idénticos.

Es una idea conocida como **diccionario autenticado** o **Merkle BST**. La usan, con variantes, Ethereum (Merkle Patricia Trie), las bases de datos autenticadas y los sistemas de certificados transparentes con búsqueda por clave.

---

## 2. ¿Qué lo hace novedoso?

El `MerkleTree` del proyecto demuestra que **un bloque está en una secuencia** (se accede por posición). El Merkle AVL demuestra que **una clave tiene un valor en un diccionario** (se accede por clave), y además permite modificar el diccionario sin reconstruirlo.

| Capacidad | Qué permite |
|---|---|
| **Búsqueda por clave en O(log n)** | Hereda el `find` del AVL: `at("ana")`, `contains("ana")`. |
| **Inserción, actualización y borrado en O(log n)** | Solo se recalculan los hashes del camino modificado y de los nodos rotados. El `MerkleTree` clásico necesita O(n) para agregar un elemento. |
| **Prueba de inclusión en O(log n)** | Se demuestra que `(clave, valor)` pertenece al diccionario con los hashes de los hermanos del camino. |
| **Hash raíz siempre al día** | Después de cada operación, `root_hash()` es O(1) y refleja el estado actual. |
| **Detección de alteraciones** | Si alguien toca un valor por fuera de la estructura, el hash deja de coincidir. |

Lo novedoso es la **combinación**: la estructura sirve a la vez como mapa ordenado (lo de `HashTable`) y como certificado criptográfico (lo de `MerkleTree`).

---

## 3. Similitudes y diferencias con lo que ya existe

### 3.1 Frente al `AVLTree` (de dónde se hereda)

| Aspecto | `AVLTree` | `MerkleAVL` |
|---|---|---|
| Orden | Por clave (`Compare`) | El mismo |
| Inserción y borrado | Con rotaciones y `m_balance` | Las mismas, **heredadas sin tocar su lógica** |
| Nodo | `AVLNode<T, R>`: `(clave, ref)` + `Balance` | El mismo nodo; el `ref` pasa a ser `(valor, hash)` |
| Qué cambia en cada operación | Estructura y factores de balance | Estructura, balance **y hashes** |
| Recorridos, `View`, dibujo, mutex | `BinaryTreeBase` (iteradores, `View`), `VisualOp`, `LockableOp` | Los mismos |
| Acceso mutable al valor | `operator[]` devuelve `Value&` | **No se puede**: modificar sin rehashear rompería la raíz (ver 5.2) |

### 3.2 Frente al `MerkleTree` clásico

| Aspecto | `MerkleTree` | `MerkleAVL` |
|---|---|---|
| ¿Dónde están los datos? | Solo en las hojas | En **todos** los nodos |
| ¿Qué decide la posición? | El índice del bloque | La **clave** (`Compare`) |
| ¿Necesita `Compare`? | No | Sí |
| Construcción | De abajo hacia arriba, en bloque | Incremental, un elemento a la vez |
| Agregar un elemento | O(n) (se reconstruye) o complejo | O(log n) |
| Rotaciones | **No hay** (cambiarían la raíz) | **Sí hay**, y cada una obliga a rehashear |
| Hash de un nodo | `H(hijoIzq \|\| hijoDer)` | `H(clave \|\| valor \|\| hashIzq \|\| hashDer)` |
| Raíz equivalente para los mismos datos | Siempre (misma secuencia → misma raíz) | **No siempre** (ver 6.5) |
| Prueba | Hermanos del camino | Hermanos **y** claves/valores de los ancestros |
| Acceso | Por índice | Por clave |

### 3.3 Frente a la `HashTable` y a Git

- La `HashTable` del proyecto ya es un AVL por clave (ver `03_hashtable.md`). El Merkle AVL es esa misma tabla **más** hashes: se puede ver como `HashTable` con certificado.
- Git no usa ninguno de los dos: usa un **DAG de Merkle** con N hijos por nodo (objetos `tree`/`blob`/`commit`). Lo que comparten es el principio: el hash de un nodo depende de los de sus hijos.

---

## 4. Diseño propuesto

```mermaid
classDiagram
    class GeneralNode~T, R~ {
        T m_value
        R m_ref
    }
    class BinaryTreeNode~T, Derived, R~ {
        Node* m_pChild[2]
        Node* m_pParent
    }
    class AVLNode~T, R~ {
        Balance m_balance
    }
    class MerkleSlot~Value, Digest~ {
        Value value
        Digest hash
    }
    class AVLTree~Traits~ {
        after_insert()
        after_remove()
        after_rotate()
        rotate()
        redistribute()
    }
    class MerkleAVL~Key, Value, Hasher~ {
        set(k, v)
        at(k)
        remove(k)
        root_hash()
        proof(k)
        verify(p, raiz)$
        operator[](k) Entry
    }
    GeneralNode <|-- BinaryTreeNode
    BinaryTreeNode <|-- AVLNode
    AVLTree <|-- MerkleAVL
    AVLNode ..> MerkleSlot : R
    MerkleAVL ..> MerkleSlot
```

Piezas nuevas: `MerkleSlot` (lo que va en el `ref`), el hasher y la clase `MerkleAVL`. Todo lo demás ya existe.

### 4.1 La idea clave: el hash vive en el `ref` del nodo

`GeneralNode<T, R>` guarda `(m_value, m_ref)`. En un AVL del proyecto:

- `m_value` es la **clave**.
- `m_ref` es el **valor asociado** (así funciona `HashTable<Key, Value>`: `Value` es el `ref_type`).

Para el Merkle AVL, el `ref_type` pasa a ser un pequeño struct con el valor **y** el hash:

```cpp
template <typename Value, typename Digest> struct MerkleSlot {
    Value value{};
    Digest hash{};

    friend std::ostream& operator<<(std::ostream& os, const MerkleSlot& slot) {
        return os << slot.value << '#' << slot.hash % 10000;
    }
};
```

Con esto **no se modifica `AVLNode`**: el nodo sigue siendo `AVLNode<Key, MerkleSlot<Value, Digest>>`, y el `operator<<` de `GeneralNode` ya imprime `(clave,valor#hash)`.

### 4.2 El hasher (política, como `Compare` o el `Hasher` del `MerkleTree`)

```cpp
template <typename Key, typename Value> struct StdMerkleAvlHasher {
    using Digest = std::size_t;

    static Digest mix(Digest seed, Digest v) {
        return seed ^ (v + 0x9e3779b97f4a7c15ULL + (seed << 6) + (seed >> 2));
    }

    static Digest node(const Key& key, const Value& value, Digest left, Digest right) {
        return mix(mix(mix(mix(0x02, std::hash<Key>{}(key)), std::hash<Value>{}(value)), left), right);
    }
};
```

- Solo hay una función, `node`, porque aquí todos los nodos son iguales (no hay hojas distintas de internos).
- Usa el prefijo `0x02` para distinguirse de los hashes del `MerkleTree` (`0x00` hoja, `0x01` interno).
- Igual que antes, `std::hash` no es criptográfico. Para seguridad real se cambia la política por SHA-256 sin tocar el árbol.

### 4.3 El nodo

No hay clase nueva. Se reutiliza `AVLNode`:

```cpp
using Node = AVLNode<Key, MerkleSlot<Value, Digest>>;
```

### 4.4 El traits

Tampoco hay uno nuevo: se reutiliza `AVLTraits`, igual que hace `HashTable`:

```cpp
using Tree = AVLTree<AVLTraits<Key, Compare, MerkleSlot<Value, Digest>>>;
```

### 4.5 ¿Heredar de `AVLTree` o no?

A diferencia del `MerkleTree` clásico, **aquí sí se hereda**:

| Opción | Ventaja | Problema |
|---|---|---|
| **A. Heredar `AVLTree` (recomendada)** | Reusa inserción, borrado, rotaciones, balance, iteradores, dibujo y mutex. Solo se sobrescriben ganchos. | Hay que exponer 2 pequeños cambios en código existente (ver 5) |
| **B. Componer un `AVLTree` por dentro** (como `HashTable`) | Encapsula todo | No puede engancharse a `after_insert` / `after_rotate`, que son `protected`; habría que recalcular todo el árbol en cada operación (O(n)) |

La razón de fondo: un Merkle AVL **sí es** un árbol de búsqueda. Sigue ordenado por clave, y con cada inserción hace exactamente lo que hace el AVL. Lo único que añade es mantener los hashes.

La herencia es **privada**. Un `AVLTree` público ofrecería `operator[]` devolviendo `Value&` y `insert` sin rehashear; con herencia privada solo se exponen con `using` las operaciones seguras (`size`, `empty`, `contains`, `clear`, `height`).

### 4.6 Los ganchos (en vez de mixins nuevos)

`BinaryTree` y `AVLTree` (y `BinaryTreeBase`, con `reset()` y `print_node()`) ya tienen funciones virtuales pensadas para extender:

| Gancho | Cuándo lo llama | Qué hace el Merkle AVL |
|---|---|---|
| `after_insert(node)` | Tras enlazar un nodo nuevo | Llama al AVL (que rebalancea) y luego rehashea **desde el nodo hasta la raíz** |
| `after_remove(parent, side)` | Tras desenlazar un nodo | Llama al AVL y rehashea **desde el padre hasta la raíz** |
| `after_rotate(x, y)` *(nuevo)* | Al final de cada rotación | Rehashea `x` (que bajó) y luego `y` (que subió) |
| `take_place(repl, node)` | Al reemplazar un nodo con dos hijos | No hace falta: el recorrido hacia la raíz ya pasa por `repl` |

Solo `after_rotate` es nuevo. Los otros ya existían.

---

## 5. Implementación

### 5.1 Cambios mínimos en código existente

Hay solo dos, y no alteran el comportamiento del AVL ni del resto del proyecto.

**1. En `containers/trees/binarytree.h`** (`BinaryTree`, que ahora hereda de `BinaryTreeBase`; la raíz es `this->m_root`), mover `find_node` de la sección `private` a la `protected` (el Merkle AVL la necesita para actualizar un valor existente y subir desde su nodo):

```cpp
protected:
    NodePtr find_node(const value_type& value) const {
        NodePtr node = this->m_root;
        while (node && !equivalent(value, node->getValue()))
            node = node->m_pChild[m_comp(node->getValue(), value)];
        return node;
    }

    virtual void after_insert(NodePtr) {}
    // ...
```

**2. En `containers/trees/avl.h`**, agregar el gancho y llamarlo al final de `rotate`:

```cpp
protected:
    virtual void after_rotate(NodePtr, NodePtr) {}

private:
    NodePtr rotate(NodePtr x, bool dir) {
        NodePtr y = Parent::rotate(x, dir);
        Balance::rotated(x->m_balance, y->m_balance, dir);
        after_rotate(x, y);
        return y;
    }
```

### 5.2 `containers/merkleavl.h`

```cpp
#ifndef __MERKLEAVL_H__
#define __MERKLEAVL_H__

#include "avl.h"
#include "traits.h"
#include <cstddef>
#include <functional>
#include <ostream>
#include <stdexcept>
#include <utility>
#include <vector>

template <typename Key, typename Value> struct StdMerkleAvlHasher {
    using Digest = std::size_t;

    static Digest mix(Digest seed, Digest v) {
        return seed ^ (v + 0x9e3779b97f4a7c15ULL + (seed << 6) + (seed >> 2));
    }

    static Digest node(const Key& key, const Value& value, Digest left, Digest right) {
        return mix(mix(mix(mix(0x02, std::hash<Key>{}(key)), std::hash<Value>{}(value)), left), right);
    }
};

template <typename Value, typename Digest> struct MerkleSlot {
    Value value{};
    Digest hash{};

    friend std::ostream& operator<<(std::ostream& os, const MerkleSlot& slot) {
        return os << slot.value << '#' << slot.hash % 10000;
    }
};

template <typename Key, typename Value, typename Hasher = StdMerkleAvlHasher<Key, Value>,
          typename Compare = std::less<Key>>
class MerkleAVL
    : private AVLTree<AVLTraits<Key, Compare, MerkleSlot<Value, typename Hasher::Digest>>> {
public:
    using Digest = typename Hasher::Digest;
    using Slot = MerkleSlot<Value, Digest>;
    using Base = AVLTree<AVLTraits<Key, Compare, Slot>>;
    using Node = typename Base::Node;
    using NodePtr = Node*;

    struct ProofStep {
        Key key;
        Value value;
        Digest sibling;
        bool went_right;
    };

    struct Proof {
        Key key;
        Value value;
        Digest left;
        Digest right;
        std::vector<ProofStep> steps;
    };

private:
    static Digest hash_of(const Node* node) { return node ? node->getRef().hash : Digest{}; }

    static void rehash(NodePtr node) {
        node->ref().hash = Hasher::node(node->getValue(), node->getRef().value,
                                        hash_of(node->m_pChild[0]), hash_of(node->m_pChild[1]));
    }

    static void rehash_up(NodePtr node) {
        for (; node; node = node->m_pParent)
            rehash(node);
    }

protected:
    void after_insert(NodePtr node) override {
        Base::after_insert(node);
        rehash_up(node);
    }

    void after_remove(NodePtr parent, bool side) override {
        Base::after_remove(parent, side);
        rehash_up(parent);
    }

    void after_rotate(NodePtr x, NodePtr y) override {
        rehash(x);
        rehash(y);
    }

public:
    class Entry {
        MerkleAVL* m_owner;
        Key m_key;

    public:
        Entry(MerkleAVL* owner, const Key& key) : m_owner(owner), m_key(key) {}

        Entry& operator=(const Value& value) {
            m_owner->set(m_key, value);
            return *this;
        }

        operator Value() const { return m_owner->at(m_key); }
    };

    using Base::size;
    using Base::empty;
    using Base::contains;
    using Base::clear;
    using Base::height;

    void print_tree(std::ostream& os, visual::Layout layout = visual::Layout::Vertical) const {
        static_cast<const Base&>(*this).print_tree(os, layout);
    }

    Entry operator[](const Key& key) { return Entry(this, key); }

    bool set(const Key& key, const Value& value) {
        if (this->insert_unique(key, Slot{value, Digest{}}).second) return true;
        NodePtr node = this->find_node(key);
        node->ref().value = value;
        rehash_up(node);
        return false;
    }

    const Value& at(const Key& key) const {
        NodePtr node = this->find_node(key);
        if (!node) throw std::out_of_range("MerkleAVL: clave inexistente");
        return node->getRef().value;
    }

    bool remove(const Key& key) { return Base::remove(key); }

    Digest root_hash() const {
        auto root = this->tree_view().root();
        if (!root) throw std::logic_error("MerkleAVL vacio");
        return root->getRef().hash;
    }

    Proof proof(const Key& key) const {
        NodePtr node = this->find_node(key);
        if (!node) throw std::out_of_range("MerkleAVL: clave inexistente");
        Proof result{node->getValue(), node->getRef().value, hash_of(node->m_pChild[0]),
                     hash_of(node->m_pChild[1]), {}};
        for (; node->m_pParent; node = node->m_pParent) {
            NodePtr parent = node->m_pParent;
            bool right = parent->m_pChild[1] == node;
            result.steps.push_back({parent->getValue(), parent->getRef().value,
                                    hash_of(parent->m_pChild[!right]), right});
        }
        return result;
    }

    static bool verify(const Proof& proof, const Digest& root) {
        Digest hash = Hasher::node(proof.key, proof.value, proof.left, proof.right);
        for (const auto& step : proof.steps)
            hash = step.went_right ? Hasher::node(step.key, step.value, step.sibling, hash)
                                   : Hasher::node(step.key, step.value, hash, step.sibling);
        return hash == root;
    }

    bool consistent() const {
        auto check = [&](auto&& self, const Node* node) -> bool {
            if (!node) return true;
            Digest expected = Hasher::node(node->getValue(), node->getRef().value,
                                           hash_of(node->m_pChild[0]), hash_of(node->m_pChild[1]));
            return expected == node->getRef().hash && self(self, node->m_pChild[0]) &&
                   self(self, node->m_pChild[1]);
        };
        return check(check, this->tree_view().root());
    }
};

#endif // __MERKLEAVL_H__
```

### 5.3 Qué hace cada parte y de dónde viene

| Parte | Qué hace | Qué reutiliza |
|---|---|---|
| `MerkleSlot` | Guarda `(valor, hash)` en el `ref` del nodo | `GeneralNode<T, R>` y su `operator<<` |
| `rehash(n)` | Recalcula el hash de **un** nodo con el de sus dos hijos | `m_pChild` |
| `rehash_up(n)` | Recalcula `n` y todos sus ancestros hasta la raíz | Mismo patrón `for (; node; node = node->m_pParent)` de `AVLTree::after_insert` |
| `after_insert` | Deja que el AVL inserte y rebalancee, luego rehashea el camino | Gancho virtual existente |
| `after_remove` | Igual, para borrado | Gancho virtual existente |
| `after_rotate` | Rehashea los dos nodos que cambiaron de hijos | Gancho nuevo, una línea en `avl.h` |
| `set(k, v)` | Inserta o actualiza | `insert_unique`, `find_node` |
| `at(k)` | Lee un valor (lanza si no existe) | `find_node` |
| `remove(k)` | Borra | `BinaryTree::remove` |
| `root_hash()` | Devuelve el hash de la raíz en O(1) | `tree_view().root()` |
| `proof(k)` / `verify` | Prueba de inclusión | `m_pParent`, `m_pChild[!right]` (igual que `MerkleTree::proof`) |
| `consistent()` | Recalcula todo desde cero y compara (para pruebas) | Recursión simple |
| `Entry` | Proxy para que `tree[k] = v` rehashee | — |

### 5.4 Por qué `operator[]` devuelve un proxy (`Entry`)

En la `HashTable`, `operator[]` devuelve `Value&` y permite `edades["ana"] += 1`. Aquí eso **rompería la estructura**: el usuario cambiaría el valor sin que nadie rehashee, y el hash raíz dejaría de coincidir con el contenido.

Por eso `operator[]` devuelve un objeto pequeño, `Entry`, que sabe dos cosas:

- **Escribir** (`tree["ana"] = 21`): llama a `set`, que actualiza y rehashea el camino.
- **Leer** (`int x = tree["ana"]`): se convierte a `Value` llamando a `at`.

Esto permite escribir `tree[k] = v` igual que en un `std::map`, pero **sin** exponer nunca una referencia mutable al valor guardado. Es la contrapartida natural del `operator[]` del árbol: allí devolver la referencia es seguro; aquí no.

La limitación: `tree["ana"] += 1` no compila directamente. Se escribe `tree["ana"] = tree["ana"] + 1`, o se añade `operator+=` al proxy si se quiere.

---

## 6. Detalles finos

### 6.1 Por qué basta rehashear "hacia arriba"

El hash de un nodo depende **solo** de su subárbol. Por lo tanto, una operación solo puede dejar hashes desactualizados en:

1. El nodo modificado y **todos sus ancestros** (su subárbol cambió).
2. Los nodos que **cambiaron de hijos** por una rotación.

El caso 1 lo cubre `rehash_up` (de abajo hacia arriba, así cada nodo ve a sus hijos ya correctos). El caso 2 lo cubre `after_rotate`.

Un detalle sutil: tras una rotación, el nodo `x` que bajó **puede dejar de ser ancestro** del nodo insertado. Si solo se rehashearan los ancestros, `x` quedaría con un hash viejo. Por eso `after_rotate` es necesario y no basta con `rehash_up` al final.

### 6.2 Rotaciones: lo opuesto al `MerkleTree`

En el `MerkleTree` clásico rotar está prohibido porque cambia la raíz. Aquí las rotaciones **sí ocurren** y **sí cambian hashes**, pero eso es correcto: el hash incluye la forma del árbol, así que dos formas distintas dan raíces distintas. Lo importante es que cada rotación deje los hashes coherentes con la nueva forma, y de eso se encarga `after_rotate`.

Una rotación toca exactamente dos nodos (`x` baja, `y` sube), así que su costo es O(1) hashes. Una doble rotación son dos rotaciones simples, o sea cuatro rehash.

### 6.3 Borrado

Al borrar un nodo con dos hijos, el AVL lo reemplaza por su sucesor (`replacement`) y `take_place` copia el balance. El nodo reemplazante conserva su propio `MerkleSlot`, y su hash se recalcula cuando `rehash_up` sube desde el padre original del reemplazo: ese recorrido pasa por la nueva posición del reemplazo y llega a la raíz. Por eso `take_place` no necesita sobrescribirse.

Durante el borrado pueden encadenarse varias rotaciones hacia arriba. Cada una dispara `after_rotate`, y el `rehash_up` final corrige los ancestros.

### 6.4 Qué se hashea

Se hashea `clave || valor || hashIzq || hashDer`. Incluir la clave es esencial: sin ella, dos diccionarios con los mismos valores pero claves distintas tendrían la misma raíz. Incluir los hashes de **ambos** hijos, con un valor fijo para "no hay hijo", evita que un hijo izquierdo se confunda con uno derecho.

### 6.5 La raíz depende de la forma (limitación importante)

Un `MerkleTree` clásico da la misma raíz para la misma secuencia de datos. Un Merkle AVL **no**: dos diccionarios con **las mismas parejas** pero insertadas en distinto orden pueden quedar con formas distintas y, por tanto, con raíces distintas.

Consecuencias:

- Sirve perfectamente para **un solo dueño** del diccionario (la hoja de cálculo, un registro) que quiere demostrar integridad y pertenencia.
- Para **comparar dos réplicas independientes** habría que usar una estructura de forma canónica (un treap o un Merkle Search Tree), donde la forma depende solo del contenido. Eso queda como extensión.

### 6.6 Pruebas de inclusión

A diferencia del `MerkleTree`, aquí el camino a la raíz **incluye datos de los ancestros**, no solo hashes de hermanos, porque cada ancestro aporta su propia clave y valor al hash:

```
Prueba de "ana" (hoja izquierda):
  nodo objetivo : clave, valor, hashIzq, hashDer
  por cada ancestro hacia arriba : clave, valor, hash del hermano, de qué lado venimos
```

`verify` rehace los hashes de abajo hacia arriba y compara con la raíz conocida. Tamaño de la prueba: O(log n).

No se incluye aún la **prueba de ausencia** ("esta clave no está"). Es posible gracias al orden del árbol (mostrando el predecesor y el sucesor adyacentes), y queda como extensión.

### 6.7 Complejidades

| Operación | Costo |
|---|---|
| `set` / inserción | O(log n) (AVL) + O(log n) hashes |
| `at` / `contains` | O(log n) |
| `remove` | O(log n) + O(log n) hashes |
| `root_hash()` | O(1) |
| `proof(k)` | O(log n) tiempo y tamaño |
| `verify(...)` | O(log n), sin el árbol |
| Memoria | n nodos, cada uno con un hash extra |

Comparado con el `MerkleTree`: agregar un elemento pasa de O(n) a O(log n), a cambio de que la raíz dependa del orden de inserción.

---

## 7. Uso esperado

```cpp
#include "containers/merkleavl.h"
#include <iostream>
#include <string>

void DemoMerkleAVL() {
    MerkleAVL<std::string, int> edades;
    edades["ana"] = 20;
    edades["eva"] = 30;
    edades["luis"] = 25;

    edades.print_tree(std::cout);

    auto raiz = edades.root_hash();
    auto prueba = edades.proof("eva");
    std::cout << MerkleAVL<std::string, int>::verify(prueba, raiz) << '\n';

    prueba.value = 99;
    std::cout << MerkleAVL<std::string, int>::verify(prueba, raiz) << '\n';

    edades["eva"] = 31;
    std::cout << (raiz != edades.root_hash()) << '\n';
    std::cout << edades.consistent() << '\n';
}
```

Salida real del prototipo (los números tras `#` son los últimos cuatro dígitos del hash y dependen de `std::hash`):

```
        (eva,30#5971)[0]
       ┌────────┴─────────┐
(ana,20#849)[0]   (luis,25#8643)[0]
```

Y las líneas de comprobación:

```
1     ← la prueba de "eva" verifica contra la raíz
0     ← con el valor alterado (99) la prueba se rechaza
1     ← al actualizar "eva", la raíz cambió
1     ← todos los hashes del árbol son coherentes
```

Prueba de estrés usada en el prototipo: 20 000 operaciones aleatorias (`tree[k] = v` y `remove`) sobre 500 claves, comparando contra un `std::map`. Después de cada operación se verificó `consistent()` y el tamaño; al final, las 340 claves restantes tenían prueba válida y una prueba alterada fue rechazada. Altura final: 10 para 340 claves (el AVL sigue balanceado).

---

## 8. Resumen

- Un Merkle AVL es un **AVL ordenado por clave en el que cada nodo guarda un hash** de `(clave, valor, hashIzq, hashDer)`. La raíz resume todo el diccionario.
- Lo nuevo frente al `MerkleTree` clásico: se accede **por clave**, se **modifica en O(log n)** y la raíz está siempre actualizada. Lo pagas con que la raíz depende de la forma del árbol y con que las pruebas son un poco más grandes.
- Se parece a lo que ya hay porque **es** un `AVLTree`: hereda inserción, borrado, rotaciones, balance, iteradores, dibujo y mutex.
- Se diferencia en que el `ref` guarda `(valor, hash)`, las **rotaciones obligan a rehashear** y no se puede exponer una referencia mutable al valor.
- Reutiliza: `AVLNode`, `AVLTraits`, `Balance`, `GeneralNode` (con `MerkleSlot` como `ref`), `after_insert`, `after_remove`, `m_pParent`, `View`, `VisualOp` y el patrón de subir por `m_pParent`.
- Cambia solo **dos cosas** en código existente: `find_node` pasa a `protected` y `AVLTree` gana el gancho `after_rotate`.
- Hereda **de forma privada** para no filtrar `operator[]` ni `insert` mutables, y expone `operator[]` mediante un proxy que rehashea al escribir.
- En la hoja de cálculo (`07_spreadsheet.md`) puede sustituir al `MerkleTree` + reconstrucción: las celdas viven en un único `MerkleAVL<string, Cell>` y el hash de la hoja se mantiene incremental.
