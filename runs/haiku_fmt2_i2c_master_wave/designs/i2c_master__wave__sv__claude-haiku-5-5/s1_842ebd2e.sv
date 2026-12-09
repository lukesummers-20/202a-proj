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
    S_IDLE  = 3'd0,
    S_START = 3'd1,
    S_BIT   = 3'd2,
    S_ACK   = 3'd3,
    S_STOP  = 3'd4
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  sh;
  logic [2:0]  bitn;
  logic [1:0]  qtr;
  logic [15:0] pc;
  logic        tip, iflag, al, busy, rxack, held;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        scl_prev, sda_prev;
  logic        acc, en, ien, qend, samp, bus_start, bus_stop, al_evt;
  logic        bitv;
  logic [7:0]  sr;

  assign en        = ctr[7];
  assign ien       = ctr[6];
  assign acc       = cyc_i & stb_i & ~ack_o;
  assign qend      = (pc == prer);
  assign samp      = (st != S_IDLE) && (qtr == 2'd1) && qend;
  assign bus_start = scl_prev & scl_i & sda_prev & ~sda_i;
  assign bus_stop  = scl_prev & scl_i & ~sda_prev & sda_i;
  assign al_evt   = ((st == S_BIT) && samp && cmd_wr && sh[bitn] && ~sda_i) ||
                    ((st == S_ACK) && samp && cmd_rd && cmd_ack && ~sda_i) ||
                    ((st != S_IDLE) && (st != S_STOP) && bus_stop);
  assign sr = {rxack, busy, al, 3'b000, tip, iflag};

  always_comb begin
    inta_o = iflag & ien;
  end

  // Line drive, derived from state and quarter index
  always_comb begin
    bitv  = 1'b1;
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
      S_IDLE: begin
        scl_o = ~held;
        sda_o = ~held;
      end
      S_START: begin
        case (qtr)
          2'd0:    begin scl_o = ~held; sda_o = 1'b1; end
          2'd1:    begin scl_o = 1'b1;  sda_o = 1'b1; end
          2'd2:    begin scl_o = 1'b1;  sda_o = 1'b0; end
          default: begin scl_o = 1'b0;  sda_o = 1'b0; end
        endcase
      end
      S_BIT, S_ACK: begin
        if (st == S_BIT) bitv = cmd_wr ? sh[bitn] : 1'b1;
        else             bitv = cmd_rd ? cmd_ack : 1'b1;
        scl_o = (qtr == 2'd1) || (qtr == 2'd2);
        sda_o = bitv;
      end
      default: begin // S_STOP
        case (qtr)
          2'd0:    begin scl_o = 1'b0; sda_o = 1'b0; end
          2'd1:    begin scl_o = 1'b1; sda_o = 1'b0; end
          default: begin scl_o = 1'b1; sda_o = 1'b1; end
        endcase
      end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st        <= S_IDLE;
      prer      <= 16'hFFFF;
      ctr       <= 8'h00;
      txr       <= 8'h00;
      rxr       <= 8'h00;
      sh        <= 8'h00;
      bitn      <= 3'd7;
      qtr       <= 2'd0;
      pc        <= 16'd0;
      tip       <= 1'b0;
      iflag     <= 1'b0;
      al        <= 1'b0;
      busy      <= 1'b0;
      rxack     <= 1'b0;
      held      <= 1'b0;
      cmd_sta   <= 1'b0;
      cmd_sto   <= 1'b0;
      cmd_rd    <= 1'b0;
      cmd_wr    <= 1'b0;
      cmd_ack   <= 1'b0;
      scl_prev  <= 1'b1;
      sda_prev  <= 1'b1;
      ack_o     <= 1'b0;
      dat_o     <= 8'h00;
    end else begin
      scl_prev <= scl_i;
      sda_prev <= sda_i;
      ack_o    <= acc;

      if (bus_start)     busy <= 1'b1;
      else if (bus_stop) busy <= 1'b0;

      // Engine
      if (st == S_IDLE) begin
        pc  <= 16'd0;
        qtr <= 2'd0;
      end else if (al_evt) begin
        st   <= S_IDLE;
        tip  <= 1'b0;
        iflag <= 1'b1;
        al   <= 1'b1;
        held <= 1'b0;
      end else if (scl_o && !scl_i) begin
        pc <= 16'd0;             // clock stretched: restart high count
      end else if (qend) begin
        pc  <= 16'd0;
        qtr <= qtr + 2'd1;
        if (samp && st == S_BIT && cmd_rd) sh[bitn] <= sda_i;
        if (samp && st == S_ACK && cmd_wr) rxack <= sda_i;
        if (qtr == 2'd3) begin
          case (st)
            S_START: begin
              held <= 1'b1;
              bitn <= 3'd7;
              if (cmd_wr || cmd_rd) st <= S_BIT;
              else if (cmd_sto)     st <= S_STOP;
              else begin
                st    <= S_IDLE;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
            end
            S_BIT: begin
              if (bitn != 3'd0) begin
                bitn <= bitn - 3'd1;
              end else begin
                st <= S_ACK;
                if (cmd_rd) rxr <= sh;
              end
            end
            S_ACK: begin
              if (cmd_sto) st <= S_STOP;
              else begin
                st    <= S_IDLE;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
            end
            S_STOP: begin
              held  <= 1'b0;
              st    <= S_IDLE;
              tip   <= 1'b0;
              iflag <= 1'b1;
            end
            default: ;
          endcase
        end
      end else begin
        pc <= pc + 16'd1;
      end

      // Bus register access
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'b000000};
          3'd3: txr        <= dat_i;
          3'd4: begin
            if (dat_i[0]) iflag <= 1'b0;
            if (en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
              tip     <= 1'b1;
              cmd_sta <= dat_i[7];
              cmd_sto <= dat_i[6];
              cmd_rd  <= dat_i[5];
              cmd_wr  <= dat_i[4];
              cmd_ack <= dat_i[3];
              if (dat_i[7]) al <= 1'b0;
              sh   <= txr;
              bitn <= 3'd7;
              qtr  <= 2'd0;
              pc   <= 16'd0;
              if (dat_i[7])                 st <= S_START;
              else if (dat_i[5] || dat_i[4]) st <= S_BIT;
              else                          st <= S_STOP;
            end
          end
          default: ;
        endcase
      end else if (acc && !we_i) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= ctr;
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= sr;
          default: dat_o <= 8'h00;
        endcase
      end
    end
  end

endmodule
