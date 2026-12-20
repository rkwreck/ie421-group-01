`timescale 1ns/1ps
module restricted_detokenizer (
  input  logic [8:0] token_id,
  output logic [1:0] class_id,
  output logic valid
);
  always_comb begin
    valid = 1'b1;
    case (token_id)
      9'd447: class_id = 2'd0; // A -> BUY
      9'd445: class_id = 2'd1; // B -> SELL
      9'd457: class_id = 2'd2; // C -> HOLD
      default: begin class_id = 2'd0; valid = 1'b0; end
    endcase
  end
endmodule
