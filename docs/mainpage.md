# Estructuras de Datos {#mainpage}

Biblioteca de contenedores genéricos en C++23 del curso CC0E5. Cada contenedor se
configura con una clase de *traits* (tipos de valor, nodo e iteradores) y hereda sus
operaciones de recorrido, impresión y lectura de un conjunto de *mixins*.

## Contenedores

| Contenedor | Descripción |
|---|---|
| Vector | Arreglo dinámico. |
| LinkedList | Lista enlazada simple o doble, según sus traits. |
| Heap | Montículo binario sobre un arreglo. |
| BinaryTree | Árbol binario de búsqueda. |
| AVLTree | Árbol binario de búsqueda balanceado. |
| HashTable | Tabla hash de pares clave-valor. |
| MerkleTree | Árbol de hashes con pruebas de inclusión. |
| ExprTree | Árbol de sintaxis (AST) de una fórmula; se evalúa en postorden. |
| Sheet | Hoja de cálculo de texto sobre HashTable y ExprTree. |
| BPlusTree | Árbol B+: valores en hojas enlazadas, rangos y recorrido sin pila. Ver `docs/18_bplustree.md`. |
| Graph | Grafo ponderado con A*, recorridos, persistencia y exportación VTK. Ver `docs/19_grafo.md`. |
| RTree | Árbol R de rectángulos: ventanas, vecino más cercano, eliminación y exportación VTK. Ver `docs/20_rtree.md`. |

## Piezas comunes

- **Nodos:** GeneralNode, LinkedListNode, DoubleLinkedNode, BinaryTreeNode, AVLNode, MerkleNode.
- **Iteradores:** GeneralIterator, VectorIterator, ListIterator, BinaryTreeIterator.
- **Traits:** VectorTraits, ListTraits, DoubleLinkedListTraits, BinaryTreeTraits, HeapTraits, BTreeTraits, BPlusTreeTraits, GraphTraits, RTreeTraits, MerkleTreeTraits, ExprTreeTraits, SheetTraits.
- **Concepts:** ComparatorFor, BTreeTraitsConcept, BPlusTreeTraitsConcept, GraphTraitsConcept, RTreeTraitsConcept, BPlusPageConcept, RTreeNodeConcept, OptionalLookup, RangeQueryable, NothrowMovable (ver `docs/17_btree_implementacion.md`, `18_bplustree.md`, `19_grafo.md` y `20_rtree.md`).
- **Concurrencia:** los árboles B, B+, R y el grafo protegen todas sus operaciones públicas con el mutex recursivo de LockableOp; cada documento detalla qué toma el mutex y qué no.
- **Mixins:** LockableOp, FirstThatOp, RFirstThatOp, CallOp, RCallOp, ApplyFunctionOp, PrintableOp, ReadableOp, VisualOp, FileOp (`save`/`load`/`save_records`/`load_records`, ver `docs/21_archivos_containers.md`).
- **Hash:** Sha256, Sha256MerkleHasher, BitcoinMerkleHasher, StdMerkleHasher.

## Cómo navegar

- [Lista de clases](annotated.html)
- [Jerarquía de clases](hierarchy.html) y su [vista gráfica](inherits.html)
- [Archivos](files.html)
