From Selvedge.Kernel Require HistoryReferences Packet.

(* The message index proves that the collected references come from the saved
   chunks. The executable collector retains only the references it selected. *)
Extraction Implicit HistoryReferences.append_physical_references [1].
Extraction Implicit HistoryReferences.validate_physical_references [1].
Extraction Implicit Packet.append_history_references [1].
Extraction Implicit Packet.history_references_valid [1].
Extraction Implicit selvedge_kernel_append_history_references [1].
Extraction Implicit selvedge_kernel_history_references_valid [1].
