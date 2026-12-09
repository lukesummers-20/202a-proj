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

  typedef enum logic [2:0] {S_IDLE, S_HOLD, S_STA, S_BIT, S_STO} state_t;

  state_t      st;
  logic [15:0] prer;
  logic [7:0]  ctr, txr, rxr, shreg, rdval;
  logic        rxack, busy, al, tip, ifl, held;
  logic        cmd_rd, cmd_ack, cmd_sto, sda_q;
  logic [1:0]  q;
  logic [3:0]  bitn;
  logic [15:0] cnt;
  logic        qdone, stop_seen, al_stop, al_bit, sending_one;

  // ------------------------------------------------------------------
  // Line outputs (combinational from state registers)
  // ------------------------------------------------------------------
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
      S_IDLE: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
      S_HOLD: begin
        scl_o = 1'b0;
        sda_o = 1'b0;
      end
      S_STA: begin
        scl_o = q[1];
        sda_o = (q != 2'd3);
      end
      S_BIT: begin
        scl_o = q[1];
        if (bitn != 4'd8)
          sda_o = cmd_rd ? 1'b1 : shreg[7];
        else
          sda_o = cmd_rd ? cmd_ack : 1'b1;
      end
      S_STO: begin
        scl_o = q[1];
        sda_o = (q == 2'd0) || (q == 2'd3);
      end
      default: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
    endcase
  end

  // ------------------------------------------------------------------
  // Read multiplexer
  // ------------------------------------------------------------------
  always_comb begin
    case (adr_i)
      3'd0:    rdval = prer[7:0];
      3'd1:    rdval = prer[15:8];
      3'd2:    rdval = ctr;
      3'd3:    rdval = rxr;
      3'd4:    rdval = {rxack, busy, al, 3'b000, tip, ifl};
      default: rdval = 8'h00;
    endcase
  end

  // ------------------------------------------------------------------
  // Quarter-phase and event conditions
  // ------------------------------------------------------------------
  always_comb begin
    qdone       = (cnt == prer) && (!scl_o || scl_i);
    stop_seen   = scl_i && !sda_q && sda_i;
    al_stop     = stop_seen && scl_o && ((st == S_STA) || (st == S_BIT));
    sending_one = (bitn != 4'd8) ? (!cmd_rd && shreg[7]) : (cmd_rd && cmd_ack);
    al_bit      = (st == S_BIT) && qdone && (q == 2'd3) && sending_one && !sda_i;
  end

  assign inta_o = ifl & ctr[6];

  // ------------------------------------------------------------------
  // Sequential logic
  // ------------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (rst) begin
      st      <= S_IDLE;
      prer    <= 16'hFFFF;
      ctr     <= 8'h00;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      shreg   <= 8'h00;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      ifl     <= 1'b0;
      held    <= 1'b0;
      cmd_rd  <= 1'b0;
      cmd_ack <= 1'b0;
      cmd_sto <= 1'b0;
      sda_q   <= 1'b1;
      q       <= 2'd0;
      bitn    <= 4'd0;
      cnt     <= 16'd0;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      sda_q <= sda_i;
      ack_o <= cyc_i && stb_i && !ack_o;

      // Bus monitor for BUSY
      if (scl_i && sda_q && !sda_i)
        busy <= 1'b1;
      else if (scl_i && !sda_q && sda_i)
        busy <= 1'b0;

      // Register bus access
      if (cyc_i && stb_i && !ack_o) begin
        dat_o <= rdval;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= {dat_i[7:6], 6'b0};
            3'd3: txr        <= dat_i;
            3'd4: begin
              if (dat_i[0])
                ifl <= 1'b0;
              if (ctr[7] && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                cmd_rd  <= dat_i[5];
                cmd_ack <= dat_i[3];
                cmd_sto <= dat_i[6];
                shreg   <= txr;
                bitn    <= 4'd0;
                q       <= 2'd0;
                cnt     <= 16'd0;
                if (dat_i[7]) begin
                  st   <= S_STA;
                  q    <= held ? 2'd0 : 2'd2;
                  al   <= 1'b0;
                end else if (dat_i[5] || dat_i[4]) begin
                  st   <= S_BIT;
                end else begin
                  st   <= S_STO;
                end
                if (dat_i[5] || dat_i[4])
                  tip <= 1'b1;
              end
            end
            default: ;
          endcase
        end
      end

      // Core state machine
      if (al_stop || al_bit) begin
        st   <= S_IDLE;
        held <= 1'b0;
        tip  <= 1'b0;
        al   <= 1'b1;
        ifl  <= 1'b1;
        cnt  <= 16'd0;
      end else begin
        case (st)
          S_IDLE, S_HOLD: begin
            cnt <= 16'd0;
          end
          S_STA, S_BIT, S_STO: begin
            if (qdone) begin
              cnt <= 16'd0;
              q   <= q + 2'd1;
              if (st == S_STA && q == 2'd3) begin
                st   <= S_BIT;
                q    <= 2'd0;
                bitn <= 4'd0;
              end else if (st == S_BIT && q == 2'd3) begin
                q <= 2'd0;
                if (bitn != 4'd8) begin
                  bitn  <= bitn + 4'd1;
                  shreg <= cmd_rd ? {shreg[6:0], sda_i} : {shreg[6:0], 1'b0};
                end else begin
                  bitn <= 4'd0;
                  if (!cmd_rd)
                    rxack <= sda_i;
                  else
                    rxr <= shreg;
                  if (cmd_sto) begin
                    st <= S_STO;
                  end else begin
                    st   <= S_HOLD;
                    tip  <= 1'b0;
                    ifl  <= 1'b1;
                    held <= 1'b1;
                  end
                end
              end else if (st == S_STO && q == 2'd3) begin
                st   <= S_IDLE;
                q    <= 2'd0;
                held <= 1'b0;
                tip  <= 1'b0;
                ifl  <= 1'b1;
              end
            end else if (!scl_o || scl_i) begin
              cnt <= cnt + 16'd1;
            end
          end
          default: begin
            cnt <= 16'd0;
          end
        endcase
      end
    end
  end

endmodule
