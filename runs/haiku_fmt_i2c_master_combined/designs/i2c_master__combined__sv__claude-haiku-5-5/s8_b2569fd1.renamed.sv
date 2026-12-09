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

  typedef enum logic [1:0] {
    S_IDLE = 2'd0,
    S_STA  = 2'd1,
    S_BIT  = 2'd2,
    S_STO  = 2'd3
  } state_t;

  state_t      st;
  logic [1:0]  ph;
  logic [3:0]  bitn;
  logic [15:0] prer;
  logic        ctr_en, ctr_ien;
  logic [7:0]  txr, rxr, rxsr, shreg;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        rxack, busy, al, tip, if_flag_q, held;
  logic [15:0] cnt;
  logic        prev_scl, prev_sda;
  logic        scl_d, sda_d, v, en_w, adv;
  logic        stop_det, start_det, acc, abort, al_bit, al_stop;
  logic [7:0]  rdmux;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign en_w     = ~scl_d | scl_i;
  assign stop_det  = scl_i & prev_scl & ~prev_sda & sda_i;
  assign start_det = scl_i & prev_scl & prev_sda & ~sda_i;
  assign adv      = (st != S_IDLE) && en_w && (cnt == prer);
  assign inta_o   = if_flag_q & ctr_ien;

  assign al_stop = tip & (st != S_STO) & stop_det;
  assign al_bit  = adv && (st == S_BIT) && (ph == 2'd2) &&
                   ((cmd_wr && (bitn != 4'd8) && shreg[7] && !sda_i) ||
                    (cmd_rd && (bitn == 4'd8) && cmd_ack && !sda_i));
  assign abort   = al_stop | al_bit;

  // data bit / acknowledge level driven during a BIT state
  always_comb begin
    if (bitn == 4'd8) v = cmd_wr ? 1'b1 : cmd_ack;
    else              v = cmd_wr ? shreg[7] : 1'b1;
  end

  // line levels as a function of the sequencer state
  always_comb begin
    scl_d = 1'b1;
    sda_d = 1'b1;
    case (st)
      S_IDLE: begin
        scl_d = ~held;
        sda_d = 1'b1;
      end
      S_STA: begin
        case (ph)
          2'd0:    begin scl_d = 1'b0; sda_d = 1'b1; end
          2'd1:    begin scl_d = 1'b1; sda_d = 1'b1; end
          2'd2:    begin scl_d = 1'b1; sda_d = 1'b0; end
          default: begin scl_d = 1'b0; sda_d = 1'b0; end
        endcase
      end
      S_BIT: begin
        scl_d = (ph == 2'd2);
        sda_d = v;
      end
      default: begin // S_STO
        case (ph)
          2'd0:    begin scl_d = 1'b0; sda_d = 1'b1; end
          2'd1:    begin scl_d = 1'b0; sda_d = 1'b0; end
          2'd2:    begin scl_d = 1'b1; sda_d = 1'b0; end
          default: begin scl_d = 1'b1; sda_d = 1'b1; end
        endcase
      end
    endcase
  end

  assign scl_o = scl_d;
  assign sda_o = sda_d;

  // register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rdmux = prer[7:0];
      3'd1:    rdmux = prer[15:8];
      3'd2:    rdmux = {ctr_en, ctr_ien, 6'b0};
      3'd3:    rdmux = rxr;
      3'd4:    rdmux = {rxack, busy, al, 3'b000, tip, if_flag_q};
      default: rdmux = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= S_IDLE;
      ph       <= 2'd0;
      bitn     <= 4'd0;
      prer     <= 16'hFFFF;
      ctr_en   <= 1'b0;
      ctr_ien  <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      rxsr     <= 8'h00;
      shreg    <= 8'h00;
      cmd_sta  <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      if_flag_q      <= 1'b0;
      held     <= 1'b0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      cnt      <= 16'd0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      if (st == S_IDLE || adv) cnt <= 16'd0;
      else if (en_w)           cnt <= cnt + 16'd1;

      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // sequencer
      if (abort) begin
        st   <= S_IDLE;
        held <= 1'b0;
        tip  <= 1'b0;
        al   <= 1'b1;
        if_flag_q  <= 1'b1;
      end else if (adv) begin
        case (st)
          S_STA: begin
            if (ph == 2'd3) begin
              st <= S_BIT;
              ph <= 2'd0;
            end else begin
              ph <= ph + 2'd1;
            end
          end
          S_BIT: begin
            if (ph == 2'd2) begin
              if (cmd_rd && (bitn != 4'd8)) rxsr <= {rxsr[6:0], sda_i};
              if (cmd_wr && (bitn == 4'd8)) rxack <= sda_i;
            end
            if (ph == 2'd3) begin
              ph   <= 2'd0;
              bitn <= bitn + 4'd1;
              if (bitn != 4'd8) shreg <= {shreg[6:0], 1'b0};
              if (bitn == 4'd8) begin
                if (cmd_rd) rxr <= rxsr;
                if (cmd_sto) begin
                  st <= S_STO;
                end else begin
                  st   <= S_IDLE;
                  held <= 1'b1;
                  tip  <= 1'b0;
                  if_flag_q  <= 1'b1;
                end
              end
            end else begin
              ph <= ph + 2'd1;
            end
          end
          default: begin // S_STO
            if (ph == 2'd3) begin
              st   <= S_IDLE;
              ph   <= 2'd0;
              held <= 1'b0;
              tip  <= 1'b0;
              if_flag_q  <= 1'b1;
            end else begin
              ph <= ph + 2'd1;
            end
          end
        endcase
      end

      // register bus access
      if (acc) begin
        dat_o <= rdmux;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              ctr_en  <= dat_i[7];
              ctr_ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            3'd4: begin
              if (dat_i[0]) if_flag_q <= 1'b0;
              if (ctr_en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                tip     <= 1'b1;
                cmd_sta <= dat_i[7];
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                shreg   <= txr;
                bitn    <= 4'd0;
                ph      <= 2'd0;
                if (dat_i[7]) begin
                  st  <= S_STA;
                  ph  <= held ? 2'd0 : 2'd1;
                  al  <= 1'b0;
                end else if (dat_i[5] || dat_i[4]) begin
                  st <= S_BIT;
                end else begin
                  st <= S_STO;
                end
              end
            end
            default: ;
          endcase
        end
      end
    end
  end

endmodule
