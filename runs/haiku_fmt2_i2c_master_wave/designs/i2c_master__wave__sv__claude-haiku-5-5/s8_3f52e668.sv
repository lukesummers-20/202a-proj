module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [2:0] {
    O_IDLE, O_HOLD, O_START, O_BYTE, O_ACK, O_STOP
  } op_t;

  op_t         op;
  logic [1:0]  q;
  logic [2:0]  bitn;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic        ctr_en, ctr_ien;
  logic [7:0]  txr, rxr, sh;
  logic        if_r, tip, al, busy, rxack;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        hold_sda, prev_sda, sda_last;
  logic        scl_n, sda_n;
  logic [7:0]  sr, rd_mux;
  logic        acc, cr_wr, cmd_go, iack_wr, qtick, seg_end;
  logic        arb_tx, arb_ack, bus_stop, arb_lost;

  // ---------------- bus access decode ----------------
  assign acc     = cyc_i & stb_i & ~ack_o;
  assign cr_wr   = acc & we_i & (adr_i == 3'd4);
  assign cmd_go  = cr_wr & ctr_en & (dat_i[4] | dat_i[5] | dat_i[6]) & ~tip;
  assign iack_wr = cr_wr & dat_i[0];

  assign sr = {rxack, busy, al, 3'b000, tip, if_r};

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {ctr_en, ctr_ien, 6'b000000};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = sr;
      default: rd_mux = 8'h00;
    endcase
  end

  // ---------------- quarter timing ----------------
  assign qtick   = (cnt == prer);
  assign seg_end = (q == 2'd3);

  // ---------------- arbitration / bus monitoring ----------------
  assign arb_tx   = tip & (op == O_BYTE) & ~c_rd & sda_n & q[1] & scl_i & ~sda_i;
  assign arb_ack  = tip & (op == O_ACK) & c_rd & sda_n & q[1] & scl_i & ~sda_i;
  assign bus_stop = tip & (op != O_STOP) & scl_i & ~prev_sda & sda_i;
  assign arb_lost = arb_tx | arb_ack | bus_stop;

  // ---------------- output decode ----------------
  always_comb begin
    scl_n = 1'b1;
    sda_n = 1'b1;
    case (op)
      O_IDLE: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
      O_HOLD: begin
        scl_n = 1'b0;
        sda_n = hold_sda;
      end
      O_START: begin
        case (q)
          2'd0:    begin scl_n = 1'b0; sda_n = 1'b1; end
          2'd1:    begin scl_n = 1'b1; sda_n = 1'b1; end
          2'd2:    begin scl_n = 1'b1; sda_n = 1'b0; end
          default: begin scl_n = 1'b0; sda_n = 1'b0; end
        endcase
      end
      O_BYTE: begin
        scl_n = q[1];
        sda_n = (q == 2'd0) ? sda_last : (c_rd ? 1'b1 : sh[7]);
      end
      O_ACK: begin
        scl_n = q[1];
        sda_n = (q == 2'd0) ? sda_last : (c_rd ? c_ack : 1'b1);
      end
      O_STOP: begin
        case (q)
          2'd0:    begin scl_n = 1'b0; sda_n = sda_last; end
          2'd1:    begin scl_n = 1'b0; sda_n = 1'b0; end
          2'd2:    begin scl_n = 1'b1; sda_n = 1'b0; end
          default: begin scl_n = 1'b1; sda_n = 1'b1; end
        endcase
      end
      default: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
    endcase
  end

  always_comb begin
    scl_o  = scl_n;
    sda_o  = sda_n;
    inta_o = if_r & ctr_ien;
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      ctr_en   <= 1'b0;
      ctr_ien  <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      bitn     <= 3'd0;
      if_r     <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      op       <= O_IDLE;
      q        <= 2'd0;
      cnt      <= 16'd0;
      hold_sda <= 1'b1;
      prev_sda <= 1'b1;
      sda_last <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      prev_sda <= sda_i;
      ack_o    <= acc;
      if (acc) dat_o <= rd_mux;

      // bus START / STOP tracking for BUSY
      if (scl_i && prev_sda && !sda_i) busy <= 1'b1;
      else if (scl_i && !prev_sda && sda_i) busy <= 1'b0;

      // register writes
      if (acc && we_i) begin
        if (adr_i == 3'd0) prer[7:0]  <= dat_i;
        if (adr_i == 3'd1) prer[15:8] <= dat_i;
        if (adr_i == 3'd2) begin
          ctr_en  <= dat_i[7];
          ctr_ien <= dat_i[6];
        end
        if (adr_i == 3'd3) txr <= dat_i;
      end

      if (iack_wr) if_r <= 1'b0;

      if (cmd_go) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
      end

      // command engine
      if (arb_lost) begin
        op    <= O_IDLE;
        q     <= 2'd0;
        cnt   <= 16'd0;
        tip   <= 1'b0;
        al    <= 1'b1;
        if_r  <= 1'b1;
      end else if (cmd_go) begin
        tip  <= 1'b1;
        cnt  <= 16'd0;
        bitn <= 3'd7;
        sh   <= txr;
        q    <= 2'd0;
        if (dat_i[7]) begin
          op <= O_START;
          q  <= (op == O_HOLD) ? 2'd0 : 2'd1;
        end else if (dat_i[4] | dat_i[5]) begin
          op <= O_BYTE;
        end else begin
          op <= O_STOP;
          q  <= (op == O_HOLD) ? 2'd1 : 2'd0;
        end
      end else if (op == O_IDLE || op == O_HOLD) begin
        cnt      <= 16'd0;
        sda_last <= sda_n;
      end else if (scl_n && !scl_i) begin
        // clock stretched by slave: restart the high-phase count
        cnt <= 16'd0;
      end else if (!qtick) begin
        cnt <= cnt + 16'd1;
      end else begin
        cnt      <= 16'd0;
        sda_last <= sda_n;
        if (!seg_end) begin
          q <= q + 2'd1;
        end else begin
          q <= 2'd0;
          case (op)
            O_START: begin
              if (c_wr || c_rd) begin
                op   <= O_BYTE;
                bitn <= 3'd7;
              end else if (c_sto) begin
                op <= O_STOP;
              end else begin
                op       <= O_HOLD;
                hold_sda <= sda_n;
                tip      <= 1'b0;
                if_r     <= 1'b1;
              end
            end
            O_BYTE: begin
              if (c_rd) begin
                sh <= {sh[6:0], sda_i};
                if (bitn == 3'd0) rxr <= {sh[6:0], sda_i};
              end else begin
                sh <= {sh[6:0], 1'b0};
              end
              if (bitn == 3'd0) op <= O_ACK;
              else bitn <= bitn - 3'd1;
            end
            O_ACK: begin
              if (!c_rd) rxack <= sda_i;
              if (c_sto) begin
                op <= O_STOP;
              end else begin
                op       <= O_HOLD;
                hold_sda <= sda_n;
                tip      <= 1'b0;
                if_r     <= 1'b1;
              end
            end
            O_STOP: begin
              op   <= O_IDLE;
              tip  <= 1'b0;
              if_r <= 1'b1;
            end
            default: ;
          endcase
        end
      end
    end
  end

endmodule
